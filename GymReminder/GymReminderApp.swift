import SwiftUI
import UserNotifications
import AudioToolbox

@main
struct GymReminderApp: App {
    init() {
        Store.shared.requestAuthorization()
    }
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @StateObject private var store = Store.shared
    @State private var editing: Habit?
    @State private var isNew = false
    private let names = Calendar.current.shortWeekdaySymbols

    private var doneTodayCount: Int {
        store.habits.filter { $0.done.contains(dayKey()) }.count
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header

                        if store.habits.isEmpty {
                            emptyState
                        } else {
                            VStack(spacing: 14) {
                                ForEach(store.habits) { h in
                                    HabitCard(habit: h, names: names) {
                                        let wasDone = h.done.contains(dayKey())
                                        store.toggle(h.id.uuidString)
                                        if !wasDone { AudioServicesPlaySystemSound(1057) } // only on complete, not un-complete
                                    }
                                    .contentShape(Rectangle())
                                    .onTapGesture { editing = h }
                                    .contextMenu {
                                        Button("Edit") { editing = h }
                                        Button("Delete", role: .destructive) {
                                            if let i = store.habits.firstIndex(where: { $0.id == h.id }) {
                                                store.delete(at: IndexSet(integer: i))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                    .padding(.bottom, 80)
                }

                Button {
                    isNew = true
                } label: {
                    Image(systemName: "plus")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.black)
                        .frame(width: 58, height: 58)
                        .background(Theme.accent, in: Circle())
                        .shadow(color: Theme.accent.opacity(0.4), radius: 12, y: 6)
                }
                .padding(24)
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $editing) { h in
                HabitEditor(habit: h) { updated in store.update(updated) }
            }
            .sheet(isPresented: $isNew) {
                HabitEditor(habit: Habit(name: "", days: [])) { new in store.add(new) }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Hey Aziz")
                .font(.largeTitle.bold())
                .foregroundStyle(.white)
            Text(store.habits.isEmpty ? "Let's set up your first reminder" :
                 "\(doneTodayCount) of \(store.habits.count) done today")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.top, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bell.badge")
                .font(.system(size: 40))
                .foregroundStyle(Theme.accent)
            Text("No reminders yet")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Tap the + button to add one.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }
}

private struct HabitCard: View {
    let habit: Habit
    let names: [String]
    let onToggle: () -> Void

    private var done: Bool { habit.done.contains(dayKey()) }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: habitIcon(for: habit.name))
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 3) {
                Text(habit.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .strikethrough(done, color: Theme.textSecondary)
                Text(scheduleLine)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
            }

            Spacer()

            Button(action: onToggle) {
                Image(systemName: done ? "checkmark" : "")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(done ? Color.black : .clear)
                    .frame(width: 30, height: 30)
                    .background(done ? Theme.accent : Color.clear, in: Circle())
                    .overlay(Circle().stroke(done ? Color.clear : Theme.accent, lineWidth: 2))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var scheduleLine: String {
        let days = habit.days.sorted().map { String(names[$0 - 1].prefix(3)) }.joined(separator: " · ")
        let time = String(format: "%02d:%02d", habit.hour, habit.minute)
        return "\(days) · \(time)"
    }
}

struct HabitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var habit: Habit
    var onSave: (Habit) -> Void
    private let names = Calendar.current.shortWeekdaySymbols

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("NAME").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                            TextField("e.g. Gym", text: $habit.name)
                                .foregroundStyle(.white)
                                .padding(14)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("DAYS").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                            HStack(spacing: 8) {
                                ForEach(1...7, id: \.self) { d in
                                    let selected = habit.days.contains(d)
                                    Button {
                                        if selected { habit.days.remove(d) } else { habit.days.insert(d) }
                                    } label: {
                                        Text(String(names[d - 1].prefix(1)))
                                            .font(.subheadline.bold())
                                            .foregroundStyle(selected ? .black : .white)
                                            .frame(width: 38, height: 38)
                                            .background(selected ? Theme.accent : Theme.card, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("TIME").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                            TimeStepper(hour: $habit.hour, minute: $habit.minute)
                        }

                        Button {
                            onSave(habit)
                            dismiss()
                        } label: {
                            Text("Save Reminder")
                                .font(.headline)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(16)
                                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .buttonStyle(.plain)
                        .disabled(habit.name.trimmingCharacters(in: .whitespaces).isEmpty || habit.days.isEmpty)
                        .opacity(habit.name.trimmingCharacters(in: .whitespaces).isEmpty || habit.days.isEmpty ? 0.4 : 1)
                    }
                    .padding(20)
                }
            }
            .navigationTitle(habit.name.isEmpty ? "New Reminder" : "Edit Reminder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(Theme.accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct TimeStepper: View {
    @Binding var hour: Int
    @Binding var minute: Int

    var body: some View {
        HStack(spacing: 0) {
            Picker("Hour", selection: $hour) {
                ForEach(0..<24, id: \.self) { h in
                    Text(String(format: "%02d", h))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .tag(h)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)

            Text(":")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Picker("Minute", selection: $minute) {
                ForEach(0..<60, id: \.self) { m in
                    Text(String(format: "%02d", m))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .tag(m)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 140)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
    }
}
