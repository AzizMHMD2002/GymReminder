import Foundation
import UserNotifications
import WidgetKit
import AppIntents
import Security
import UIKit

// Both App Groups and Keychain Sharing turned out to be dead ends for a free
// Apple ID through Sideloadly: the custom entitlement never actually came
// through intact on-device, even after fixing CI to embed it, and a free
// account can't enable App Groups at all regardless. The app and widget
// extension are two separate sandboxed processes with no shared container
// without a working entitlement, so there is no fully "proper" free fix.
//
// What's left: the app's own storage (Keychain, no custom access group —
// that needs no entitlement and is reliably private to the app itself),
// plus a best-effort bridge through UIPasteboard.general for the widget.
// The general pasteboard needs no entitlement either, and apps signed with
// the same Team ID (which the app and its own widget extension always are)
// are exempt from the "X pasted from Y" privacy prompt. The tradeoff: it's
// a single global, OS-wide resource, so if the user copies something in a
// completely different app afterwards, the widget's snapshot can go stale
// until the app is next opened (which republishes it). Good enough for a
// personal widget; the app's own data never depends on the pasteboard.
private let keychainService = "com.abdulaziz.gymreminder.habits"

enum KeychainStore {
    static func save(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func load() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }
}

struct HabitTime: Identifiable, Codable, Equatable {
    var id = UUID()
    var hour: Int
    var minute: Int
}

// The sound files are tiny generated tones bundled with the app (see
// GymReminder/Sounds/*.wav); `nil` means "use the system default sound".
enum HabitSound {
    static let options: [(label: String, file: String?)] = [
        ("Default", nil),
        ("Chime", "tone_chime.wav"),
        ("Bell", "tone_bell.wav"),
        ("Ping", "tone_ping.wav"),
        ("Buzz", "tone_buzz.wav"),
    ]
}

struct Habit: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var days: Set<Int>              // 1 = Sunday ... 7 = Saturday
    var times: [HabitTime] = [HabitTime(hour: 18, minute: 0)]
    var done: Set<String> = []      // days completed, "yyyy-MM-dd"
    var notes: String = ""
    var archived: Bool = false
    var soundFile: String? = nil    // nil = default system sound

    init(id: UUID = UUID(), name: String, days: Set<Int>,
         times: [HabitTime] = [HabitTime(hour: 18, minute: 0)],
         done: Set<String> = [], notes: String = "", archived: Bool = false,
         soundFile: String? = nil) {
        self.id = id
        self.name = name
        self.days = days
        self.times = times.isEmpty ? [HabitTime(hour: 18, minute: 0)] : times
        self.done = done
        self.notes = notes
        self.archived = archived
        self.soundFile = soundFile
    }

    // Manual, tolerant Codable so adding a field never breaks decoding of
    // habits saved by an older build (a plain synthesized Decodable requires
    // every key to be present and would silently wipe all stored reminders
    // the moment the schema changes — it already nearly did once).
    // `legacyHour`/`legacyMinute` read the single hour/minute a pre-"times"
    // build saved, so upgrading doesn't lose anyone's existing reminder time.
    enum CodingKeys: String, CodingKey {
        case id, name, days, times, done, notes, archived, soundFile
        case legacyHour = "hour", legacyMinute = "minute"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        days = try c.decodeIfPresent(Set<Int>.self, forKey: .days) ?? []
        if let decodedTimes = try c.decodeIfPresent([HabitTime].self, forKey: .times), !decodedTimes.isEmpty {
            times = decodedTimes
        } else {
            let legacyHour = try c.decodeIfPresent(Int.self, forKey: .legacyHour) ?? 18
            let legacyMinute = try c.decodeIfPresent(Int.self, forKey: .legacyMinute) ?? 0
            times = [HabitTime(hour: legacyHour, minute: legacyMinute)]
        }
        done = try c.decodeIfPresent(Set<String>.self, forKey: .done) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        soundFile = try c.decodeIfPresent(String.self, forKey: .soundFile)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(days, forKey: .days)
        try c.encode(times, forKey: .times)
        try c.encode(done, forKey: .done)
        try c.encode(notes, forKey: .notes)
        try c.encode(archived, forKey: .archived)
        try c.encodeIfPresent(soundFile, forKey: .soundFile)
    }
}

// A lightweight on-device parser (no network call, no API key, nothing to
// pay for or wait on) that turns a typed sentence like "remind me to
// stretch every weekday at 7am" into a draft Habit. It's deliberately
// simple pattern-matching rather than a true language model, which is
// fine because the result always opens in the normal editor afterward —
// anything it gets wrong (or can't find) is a one-tap fix there rather
// than a silent mistake.
enum ReminderParser {
    // Full day names plus common abbreviations, each mapped to its weekday
    // number (1 = Sunday ... 7 = Saturday, matching Habit.days). Longer and
    // shorter forms can coexist safely because every match below is done
    // with \b...\b word boundaries, so "tue" never matches inside "tuesday".
    private static let dayAliases: [(word: String, num: Int)] = [
        ("sunday", 1), ("sun", 1),
        ("monday", 2), ("mon", 2),
        ("tuesday", 3), ("tue", 3), ("tues", 3),
        ("wednesday", 4), ("wed", 4), ("weds", 4),
        ("thursday", 5), ("thu", 5), ("thur", 5), ("thurs", 5),
        ("friday", 6), ("fri", 6),
        ("saturday", 7), ("sat", 7),
    ]
    private static let dayNumByWord: [String: Int] =
        Dictionary(uniqueKeysWithValues: dayAliases.map { ($0.word, $0.num) })
    private static let dayWordPattern = dayAliases.map { $0.word }.joined(separator: "|")

    private static let namedTimes: [(word: String, hour: Int, minute: Int)] = [
        ("noon", 12, 0), ("midnight", 0, 0),
        ("morning", 9, 0), ("afternoon", 15, 0),
        ("evening", 18, 0), ("night", 21, 0),
    ]

    private static let leadIns = [
        "please remind me to ", "please remind me that ", "please remind me ",
        "remind me to ", "remind me that ", "remind me ", "remind to ",
        "reminder to ", "reminder that ", "reminder: ",
        "set a reminder to ", "set a reminder that ", "set a reminder for ",
        "add a reminder to ", "add a reminder for ",
        "create a reminder to ", "create a reminder for ",
        "don't forget to ", "dont forget to ",
        "note to self to ", "note to self: ", "note to self ",
        "i need to ", "i want to ", "i should ", "i have to ", "make sure i ",
    ]

    private static let stopwords: Set<String> = ["every", "each", "on", "at", "please", "thanks"]

    static func parse(_ raw: String) -> Habit {
        var text = raw.lowercased()

        // Normalize list separators ("mon, wed, fri" / "mon & fri" / "mon/fri")
        // to plain spaces/"and" so the day-word scan below sees every item.
        for sep in [",", "/", "&"] {
            text = text.replacingOccurrences(of: sep, with: " and ")
        }

        for lead in leadIns where text.hasPrefix(lead) {
            text.removeFirst(lead.count)
            break
        }

        // --- days ---
        var days: Set<Int> = []

        if text.contains("every day") || text.contains("everyday") || text.contains("daily") {
            days = [1, 2, 3, 4, 5, 6, 7]
            for token in ["every day", "everyday", "daily"] {
                text = text.replacingOccurrences(of: token, with: "")
            }
        }
        if text.contains("weekend") {
            days.formUnion([1, 7])
            text = text.replacingOccurrences(of: "weekends", with: "")
            text = text.replacingOccurrences(of: "weekend", with: "")
        }
        if text.contains("weekday") {
            days.formUnion([2, 3, 4, 5, 6])
            text = text.replacingOccurrences(of: "weekdays", with: "")
            text = text.replacingOccurrences(of: "weekday", with: "")
        }

        // Day ranges, e.g. "monday to friday", "mon-fri", "tue through thu".
        if let regex = try? NSRegularExpression(
            pattern: #"\b(\#(dayWordPattern))\b\s*(?:to|through|until|-|–)\s*\b(\#(dayWordPattern))\b"#
        ) {
            let matches = allMatches(regex, in: text)
            var consumed: [NSRange] = []
            let ns = text as NSString
            for m in matches {
                let w1 = ns.substring(with: m.range(at: 1))
                let w2 = ns.substring(with: m.range(at: 2))
                guard let start = dayNumByWord[w1], let end = dayNumByWord[w2] else { continue }
                if start <= end {
                    days.formUnion(start...end)
                } else {
                    days.formUnion(start...7)
                    days.formUnion(1...end)
                }
                consumed.append(m.range(at: 0))
            }
            text = removing(consumed, from: text)
        }

        // Whatever single day names/abbreviations are left (ranges above already
        // consumed theirs, so they won't be double-counted here).
        if let regex = try? NSRegularExpression(pattern: #"\b(\#(dayWordPattern))\b"#) {
            let matches = allMatches(regex, in: text)
            var consumed: [NSRange] = []
            let ns = text as NSString
            for m in matches {
                let w = ns.substring(with: m.range(at: 1))
                if let num = dayNumByWord[w] { days.insert(num) }
                consumed.append(m.range(at: 0))
            }
            text = removing(consumed, from: text)
        }

        if days.isEmpty { days = [1, 2, 3, 4, 5, 6, 7] } // no day mentioned: default to every day

        // --- times --- (collects every time mentioned, so "at 8am and 8pm"
        // or "morning and evening" become two reminder times, not just one)
        var times: [HabitTime] = []

        if let regex = try? NSRegularExpression(pattern: #"\b([01]?\d|2[0-3])(:([0-5]\d))?\s*(am|pm)\b"#) {
            let matches = allMatches(regex, in: text)
            var consumed: [NSRange] = []
            let ns = text as NSString
            for m in matches {
                var h = Int(ns.substring(with: m.range(at: 1))) ?? 18
                let min = m.range(at: 3).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 3))) ?? 0) : 0
                let suffix = ns.substring(with: m.range(at: 4))
                if suffix == "pm" && h != 12 { h += 12 }
                if suffix == "am" && h == 12 { h = 0 }
                times.append(HabitTime(hour: h, minute: min))
                consumed.append(m.range(at: 0))
            }
            text = removing(consumed, from: text)
        }

        if times.isEmpty, let regex = try? NSRegularExpression(pattern: #"\b([01]?\d|2[0-3])\s*o.?clock\b"#) {
            let matches = allMatches(regex, in: text)
            var consumed: [NSRange] = []
            let ns = text as NSString
            for m in matches {
                let h = Int(ns.substring(with: m.range(at: 1))) ?? 18
                times.append(HabitTime(hour: h, minute: 0))
                consumed.append(m.range(at: 0))
            }
            text = removing(consumed, from: text)
        }

        if times.isEmpty, let regex = try? NSRegularExpression(pattern: #"\bat\s+([01]?\d|2[0-3])(:([0-5]\d))?\b"#) {
            let matches = allMatches(regex, in: text)
            var consumed: [NSRange] = []
            let ns = text as NSString
            for m in matches {
                let h = Int(ns.substring(with: m.range(at: 1))) ?? 18
                let min = m.range(at: 3).location != NSNotFound ? (Int(ns.substring(with: m.range(at: 3))) ?? 0) : 0
                times.append(HabitTime(hour: h, minute: min))
                consumed.append(m.range(at: 0))
            }
            text = removing(consumed, from: text)
        }

        if times.isEmpty {
            for (word, h, m) in namedTimes where text.contains(word) {
                times.append(HabitTime(hour: h, minute: m))
                text = text.replacingOccurrences(of: word, with: "")
            }
        }

        if times.isEmpty { times = [HabitTime(hour: 18, minute: 0)] }

        // --- whatever's left becomes the name ---
        let words = text.split(separator: " ")
            .map { $0.trimmingCharacters(in: .punctuationCharacters) }
            .filter { !$0.isEmpty && !stopwords.contains($0) }
        var name = words.joined(separator: " ")
        if name.isEmpty { name = "New Reminder" }
        name = name.prefix(1).uppercased() + name.dropFirst()

        return Habit(name: name, days: days, times: times)
    }

    private static func allMatches(_ regex: NSRegularExpression, in text: String) -> [NSTextCheckingResult] {
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
    }

    // Removes every given range from `text`, in reverse order so earlier
    // ranges stay valid as later ones are deleted.
    private static func removing(_ ranges: [NSRange], from text: String) -> String {
        var result = text
        for range in ranges.sorted(by: { $0.location > $1.location }) {
            if let swiftRange = Range(range, in: result) {
                result.removeSubrange(swiftRange)
            }
        }
        return result
    }
}

func dayKey(_ d: Date = .now) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: d)
}

// Best-effort snapshot shared via the general pasteboard so the widget
// extension (a separate process/container) can display something, and so a
// tap on the widget can be picked up by the app next time it's opened.
// `revision` is a simple monotonic counter: whichever side sees a higher
// revision than it last knew about has newer data to adopt.
private struct WidgetSnapshot: Codable {
    var habits: [Habit]
    var revision: Int
}

private enum WidgetBridge {
    static let pasteboardType = "com.abdulaziz.gymreminder.snapshot"

    static func publish(_ snapshot: WidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UIPasteboard.general.setItems([[pasteboardType: data]], options: [.localOnly: true])
    }

    static func read() -> WidgetSnapshot? {
        guard let data = UIPasteboard.general.data(forPasteboardType: pasteboardType) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

final class Store: ObservableObject {
    static let shared = Store()
    @Published var habits: [Habit] = [] { didSet { save() } }
    private var revision = 0

    init() {
        load()
        incorporateWidgetChanges()
    }

    func load() {
        if let data = KeychainStore.load(),
           let list = try? JSONDecoder().decode([Habit].self, from: data) { habits = list }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(habits) { KeychainStore.save(data) }
        revision += 1
        WidgetBridge.publish(WidgetSnapshot(habits: habits, revision: revision))
        WidgetCenter.shared.reloadAllTimelines()
        schedule()
    }

    // Call when the app becomes active, to pick up any toggle made from the
    // widget (a separate process) while the app wasn't running.
    func incorporateWidgetChanges() {
        guard let snapshot = WidgetBridge.read(), snapshot.revision > revision else { return }
        revision = snapshot.revision
        habits = snapshot.habits // triggers didSet -> save(), republishing as the app's own
    }

    func toggle(_ id: String, on date: Date = Date()) {
        guard let i = habits.firstIndex(where: { $0.id.uuidString == id }) else { return }
        let k = dayKey(date)
        if habits[i].done.contains(k) { habits[i].done.remove(k) } else { habits[i].done.insert(k) }
    }

    func add(_ h: Habit) {
        habits.append(h)
    }

    func update(_ h: Habit) {
        guard let i = habits.firstIndex(where: { $0.id == h.id }) else { return }
        habits[i] = h
    }

    func delete(at offsets: IndexSet) {
        habits.remove(atOffsets: offsets)
    }

    func setArchived(_ id: UUID, archived: Bool) {
        guard let i = habits.firstIndex(where: { $0.id == id }) else { return }
        habits[i].archived = archived
    }

    // Reorders within just the active-or-archived group the caller asks
    // for, leaving the other group's relative order untouched — so
    // reordering your active reminders never shuffles archived ones (or
    // vice versa) even though they share one underlying array.
    func move(fromOffsets: IndexSet, toOffset: Int, archived: Bool) {
        var group = habits.filter { $0.archived == archived }
        group.move(fromOffsets: fromOffsets, toOffset: toOffset)
        var iterator = group.makeIterator()
        habits = habits.map { $0.archived == archived ? (iterator.next() ?? $0) : $0 }
    }

    func requestAuthorization() {
        let center = UNUserNotificationCenter.current()
        center.delegate = NotificationDelegate.shared
        let done = UNNotificationAction(identifier: "MARK_DONE", title: "Mark Done", options: [])
        let snooze = UNNotificationAction(identifier: "SNOOZE_10", title: "Snooze 10 min", options: [])
        let category = UNNotificationCategory(identifier: "HABIT_REMINDER", actions: [done, snooze],
                                               intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func schedule() {
        let c = UNUserNotificationCenter.current()
        c.removeAllPendingNotificationRequests()
        for h in habits where !h.archived {
            for d in h.days {
                for t in h.times {
                    let content = UNMutableNotificationContent()
                    content.title = h.name
                    content.body = "Time for it! Open the app to mark it done."
                    content.sound = soundValue(for: h.soundFile)
                    content.categoryIdentifier = "HABIT_REMINDER"
                    content.userInfo = ["habitID": h.id.uuidString]
                    var comp = DateComponents()
                    comp.weekday = d; comp.hour = t.hour; comp.minute = t.minute
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comp, repeats: true)
                    c.add(UNNotificationRequest(identifier: "\(h.id)-\(d)-\(t.id)", content: content, trigger: trigger))
                }
            }
        }
    }
}

func soundValue(for file: String?) -> UNNotificationSound {
    guard let file else { return .default }
    return UNNotificationSound(named: UNNotificationSoundName(file))
}

// Handles the "Mark Done" / "Snooze 10 min" actions on a reminder
// notification, and makes sure a banner + sound still show while the app is
// open (iOS suppresses both by default in the foreground unless a delegate
// says otherwise).
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                 withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                 withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        let content = response.notification.request.content
        guard let habitID = content.userInfo["habitID"] as? String else { return }

        switch response.actionIdentifier {
        case "MARK_DONE":
            Store.shared.toggle(habitID)
        case "SNOOZE_10":
            let snoozed = UNMutableNotificationContent()
            snoozed.title = content.title
            snoozed.body = content.body
            snoozed.sound = content.sound
            snoozed.categoryIdentifier = content.categoryIdentifier
            snoozed.userInfo = content.userInfo
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 600, repeats: false)
            let request = UNNotificationRequest(identifier: "\(habitID)-snooze-\(UUID().uuidString)",
                                                 content: snoozed, trigger: trigger)
            UNUserNotificationCenter.current().add(request)
        default:
            break
        }
    }
}

// Reads/writes habit data for the widget extension's own process, which has
// no access to the app's private Keychain storage. Goes through the
// pasteboard bridge only.
enum WidgetDataSource {
    static func habits() -> [Habit] {
        WidgetBridge.read()?.habits ?? []
    }

    static func toggle(_ id: String) {
        guard var snapshot = WidgetBridge.read() else { return }
        if let i = snapshot.habits.firstIndex(where: { $0.id.uuidString == id }) {
            let k = dayKey()
            if snapshot.habits[i].done.contains(k) {
                snapshot.habits[i].done.remove(k)
            } else {
                snapshot.habits[i].done.insert(k)
            }
        }
        snapshot.revision += 1
        WidgetBridge.publish(snapshot)
    }
}

struct ToggleHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle habit"
    @Parameter(title: "ID") var id: String
    init() {}
    init(id: String) { self.id = id }
    func perform() async throws -> some IntentResult {
        WidgetDataSource.toggle(id)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
