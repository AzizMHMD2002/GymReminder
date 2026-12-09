import Foundation
import UserNotifications
import WidgetKit
import AppIntents
import Security

// App Groups turned out to be a dead end for a free Apple ID: it's not just
// that the entitlement wasn't being embedded (that part's fixed now — CI
// ad-hoc signs so Sideloadly has something to read) — Apple's developer
// portal itself refuses to enable the "App Groups" capability on an App ID
// under a free/personal-team account at all, paid Program membership only.
// No signing tool can route around a server-side restriction like that.
//
// Keychain Sharing doesn't have that problem: it only needs the Team ID,
// which free accounts do get, with no separate capability to enable. So we
// share data through the keychain instead of UserDefaults/App Groups.
// iOS resolves kSecAttrAccessGroup without the "$(AppIdentifierPrefix)" part
// as long as there's only one keychain-access-group entitled, so the bare
// suffix below keeps working whatever Team ID Sideloadly ends up signing
// with — the prefix substitution happens only inside the .entitlements file
// at sign time, not in this string.
private let keychainGroupSuffix = "com.abdulaziz.gymreminder.shared"
private let keychainService = "com.abdulaziz.gymreminder.habits"

enum KeychainStore {
    static func save(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccessGroup as String: keychainGroupSuffix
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
            kSecAttrAccessGroup as String: keychainGroupSuffix,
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
}

func dayKey(_ d: Date = .now) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: d)
}

final class Store: ObservableObject {
    static let shared = Store()
    @Published var habits: [Habit] = [] { didSet { save() } }

    init() { load() }

    func load() {
        if let data = KeychainStore.load(),
           let list = try? JSONDecoder().decode([Habit].self, from: data) { habits = list }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(habits) { KeychainStore.save(data) }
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
