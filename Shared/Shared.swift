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

struct Habit: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var days: Set<Int>          // 1 = Sunday ... 7 = Saturday
    var hour = 18
    var minute = 0
    var done: Set<String> = []  // days completed, "yyyy-MM-dd"
    var notes: String = ""

    init(id: UUID = UUID(), name: String, days: Set<Int>, hour: Int = 18, minute: Int = 0,
         done: Set<String> = [], notes: String = "") {
        self.id = id
        self.name = name
        self.days = days
        self.hour = hour
        self.minute = minute
        self.done = done
        self.notes = notes
    }

    // Manual decoding, tolerant of missing keys, so adding a new field (like
    // `notes` just now) never breaks decoding of habits saved by an older
    // build — a plain synthesized Decodable requires every key to be present
    // and would silently wipe all stored reminders the first time the schema
    // changes (ask: it already almost did, for the hour/minute/done fields).
    enum CodingKeys: String, CodingKey { case id, name, days, hour, minute, done, notes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        days = try c.decodeIfPresent(Set<Int>.self, forKey: .days) ?? []
        hour = try c.decodeIfPresent(Int.self, forKey: .hour) ?? 18
        minute = try c.decodeIfPresent(Int.self, forKey: .minute) ?? 0
        done = try c.decodeIfPresent(Set<String>.self, forKey: .done) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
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

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func schedule() {
        let c = UNUserNotificationCenter.current()
        c.removeAllPendingNotificationRequests()
        for h in habits {
            for d in h.days {
                let content = UNMutableNotificationContent()
                content.title = h.name
                content.body = "Time for it! Open the app to mark it done."
                content.sound = .default
                var comp = DateComponents()
                comp.weekday = d; comp.hour = h.hour; comp.minute = h.minute
                let trigger = UNCalendarNotificationTrigger(dateMatching: comp, repeats: true)
                c.add(UNNotificationRequest(identifier: "\(h.id)-\(d)", content: content, trigger: trigger))
            }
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
