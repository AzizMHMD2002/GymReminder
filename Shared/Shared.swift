import Foundation
import UserNotifications
import WidgetKit
import AppIntents

// Free/personal Apple IDs can't register a custom App Group ID the normal way.
// Sideloadly (via AltSign) works around this by rewriting whatever App Group
// identifier it finds in the app's entitlements, appending the device's Team ID
// to it, when it re-signs for a free account. That means the ID baked into the
// binary at build time ("group.com.abdulaziz.gymreminder") is NOT the ID the
// app actually runs with on-device — the real, patched ID only exists inside
// the embedded provisioning profile Sideloadly generates at sideload time.
// So: read it back out of that profile at runtime instead of hardcoding it.
// Both the app and the widget do this, and since Sideloadly patches the same
// original group ID the same way for every target in one signing pass, they
// end up resolving to the same final string and can share a UserDefaults suite.
private let originalAppGroup = "group.com.abdulaziz.gymreminder"

private func resolvedAppGroup() -> String {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
          let data = try? Data(contentsOf: url),
          let raw = String(data: data, encoding: .isoLatin1) else {
        return originalAppGroup
    }
    guard let start = raw.range(of: "<?xml"),
          let end = raw.range(of: "</plist>") else {
        return originalAppGroup
    }
    let plistString = String(raw[start.lowerBound..<end.upperBound])
    guard let plistData = plistString.data(using: .isoLatin1),
          let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
          let entitlements = plist["Entitlements"] as? [String: Any],
          let groups = entitlements["com.apple.security.application-groups"] as? [String],
          let match = groups.first(where: { $0.hasPrefix(originalAppGroup) }) ?? groups.first else {
        return originalAppGroup
    }
    return match
}

let appGroup = resolvedAppGroup()

struct Habit: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var days: Set<Int>          // 1 = Sunday ... 7 = Saturday
    var hour = 18
    var minute = 0
    var done: Set<String> = []  // days completed, "yyyy-MM-dd"
}

func dayKey(_ d: Date = .now) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: d)
}

final class Store: ObservableObject {
    static let shared = Store()
    private let defaults = UserDefaults(suiteName: appGroup) ?? .standard
    @Published var habits: [Habit] = [] { didSet { save() } }

    init() { load() }

    func load() {
        if let data = defaults.data(forKey: "habits"),
           let list = try? JSONDecoder().decode([Habit].self, from: data) { habits = list }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(habits) { defaults.set(data, forKey: "habits") }
        WidgetCenter.shared.reloadAllTimelines()
        schedule()
    }

    func toggle(_ id: String) {
        guard let i = habits.firstIndex(where: { $0.id.uuidString == id }) else { return }
        let k = dayKey()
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

struct ToggleHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle habit"
    @Parameter(title: "ID") var id: String
    init() {}
    init(id: String) { self.id = id }
    func perform() async throws -> some IntentResult {
        let s = Store.shared
        s.load()
        s.toggle(id)
        return .result()
    }
}
