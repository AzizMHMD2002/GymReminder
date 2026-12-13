import Foundation

#if canImport(FoundationModels)
import FoundationModels

// Describes the shape we want Apple's on-device model to fill in. This is
// separate from `Habit`/`HabitTime` in Shared.swift on purpose: those are
// compiled into the widget extension too (which has nothing to do with
// Quick Add), and keeping this file app-target-only means the widget never
// needs to link FoundationModels at all.
@available(iOS 26.0, *)
@Generable
private struct ParsedReminder {
    @Guide(description: "A short Title Case name for the reminder, 2-5 words, with no leading phrases like 'remind me to' or 'don't forget to'")
    var name: String

    @Guide(description: "Every weekday this repeats on, as lowercase full English day names (e.g. 'monday'). If the sentence names no particular day, or describes a pattern that isn't a fixed set of weekdays (like 'every other day' or 'every 3 days'), return all seven days.")
    var days: [String]

    @Guide(description: "Every time of day to send the reminder, each as 24-hour \"HH:mm\" (e.g. \"07:00\", \"18:30\"). Usually one, but include more if the sentence mentions multiple times.")
    var times: [String]
}
#endif

// Tries Apple's on-device Foundation Models framework first (private,
// no network call, no API key, free) and falls back to the fast
// rule-based `ReminderParser` whenever the model isn't available on this
// device/OS, isn't finished downloading, or fails for any reason — Quick
// Add should never just hang or error out waiting on it.
enum SmartReminderParser {
    static func parse(_ raw: String) async -> Habit {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            if let habit = try? await parseWithModel(raw) {
                return habit
            }
        }
        #endif
        return ReminderParser.parse(raw)
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, *)
    private static func parseWithModel(_ raw: String) async throws -> Habit {
        guard SystemLanguageModel.default.isAvailable else {
            throw CancellationError()
        }

        let session = LanguageModelSession(
            instructions: """
            You turn one short sentence describing a recurring reminder into \
            structured fields: a clean short name, which weekdays it repeats \
            on, and what time(s) of day to send it. Be literal about days and \
            times actually mentioned; don't invent details that aren't there.
            """
        )

        let response = try await session.respond(to: raw, generating: ParsedReminder.self)
        let parsed = response.content

        let dayNumByName: [String: Int] = [
            "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4,
            "thursday": 5, "friday": 6, "saturday": 7,
        ]
        var days = Set(parsed.days.compactMap { dayNumByName[$0.lowercased()] })
        if days.isEmpty { days = [1, 2, 3, 4, 5, 6, 7] }

        var times: [HabitTime] = parsed.times.compactMap { token -> HabitTime? in
            let parts = token.split(separator: ":")
            guard parts.count == 2,
                  let h = Int(parts[0]), let m = Int(parts[1]),
                  (0...23).contains(h), (0...59).contains(m) else { return nil }
            return HabitTime(hour: h, minute: m)
        }
        if times.isEmpty { times = [HabitTime(hour: 18, minute: 0)] }

        var name = parsed.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "New Reminder" }

        return Habit(name: name, days: days, times: times)
    }
    #endif
}
