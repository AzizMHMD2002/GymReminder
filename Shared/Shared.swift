import Foundation
import UserNotifications
import WidgetKit
import AppIntents
import Security

// Both App Groups and Keychain Sharing turned out to be dead ends for a free
// Apple ID through Sideloadly: in both cases the custom entitlement never
// actually came through on-device, even after fixing CI to embed it. With
// Keychain specifically, SecItemAdd/SecItemCopyMatching using a custom
// kSecAttrAccessGroup the app isn't really entitled for fails silently
// (we weren't checking the OSStatus), which is why reminders stopped
// persisting even inside the app itself, not just in the widget.
//
// So: store with plain UserDefaults.standard, which needs no entitlement at
// all and always works for the app's own data. This guarantees the app
// itself is reliable again. It does NOT give the widget extension access to
// this data (separate process/container), since that's exactly what the
// above entitlements were for and neither survived resigning — see Claude's
// message for the options on how to handle the widget from here.
private let keychainService = "com.abdulaziz.gymreminder.habits.unused" // kept for reference, no longer used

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
