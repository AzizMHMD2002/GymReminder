import WidgetKit
import SwiftUI
import AppIntents

struct HabitEntry: TimelineEntry {
    let date: Date
    let habits: [Habit]
}

struct GymWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HabitEntry {
        HabitEntry(date: .now, habits: [Habit(name: "Gym", days: [1, 3, 5])])
    }

    func getSnapshot(in context: Context, completion: @escaping (HabitEntry) -> Void) {
        completion(HabitEntry(date: .now, habits: todaysHabits()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HabitEntry>) -> Void) {
        let entry = HabitEntry(date: .now, habits: todaysHabits())
        // Refresh at local midnight so "today's habits" stays correct.
        let midnight = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) ?? .now.addingTimeInterval(3600)
        completion(Timeline(entries: [entry], policy: .after(midnight)))
    }

    private func todaysHabits() -> [Habit] {
        // The widget extension is a separate process from the app with no
        // access to its private storage, so it reads the best-effort
        // pasteboard snapshot instead of Store.shared.
        let weekday = Calendar.current.component(.weekday, from: .now) // 1 = Sunday
        return WidgetDataSource.habits().filter { $0.days.contains(weekday) }
    }
}

struct GymWidgetEntryView: View {
    var entry: GymWidgetProvider.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TODAY")
                .font(.caption2.bold())
                .foregroundStyle(Theme.accent)
            if entry.habits.isEmpty {
                Spacer()
                Text("Nothing scheduled")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
            } else {
                ForEach(entry.habits.prefix(3)) { h in
                    let done = h.done.contains(dayKey(entry.date))
                    Button(intent: ToggleHabitIntent(id: h.id.uuidString)) {
                        HStack(spacing: 8) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(done ? Theme.accent : Theme.textSecondary)
                            Text(h.name)
                                .strikethrough(done)
                                .foregroundStyle(done ? Theme.textSecondary : .white)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(14)
    }
}

struct GymWidget: Widget {
    let kind: String = "GymWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: GymWidgetProvider()) { entry in
            GymWidgetEntryView(entry: entry)
                .containerBackground(Theme.background, for: .widget)
        }
        .configurationDisplayName("Today's Reminders")
        .description("Shows and lets you check off today's habits.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct GymWidgetBundle: WidgetBundle {
    var body: some Widget {
        GymWidget()
    }
}
