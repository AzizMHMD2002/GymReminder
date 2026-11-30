import SwiftUI
import UserNotifications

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

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.habits) { h in
                    HStack {
                        Button { store.toggle(h.id.uuidString) } label: {
                            Image(systemName: h.done.contains(dayKey()) ? "checkmark.circle.fill" : "circle")
                                .font(.title2)
                        }.buttonStyle(.plain)
                        VStack(alignment: .leading) {
                            Text(h.name).font(.headline)
                            Text(h.days.sorted().map { String(names[$0 - 1].prefix(3)) }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%02d:%02d", h.hour, h.minute)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = h }
                }
                .onDelete { store.delete(at: $0) }
            }
            .navigationTitle("Reminders")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { isNew = true } label: { Image(systemName: "plus") }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    EditButton()
                }
            }
            .overlay {
                if store.habits.isEmpty {
                    ContentUnavailableView("No reminders yet", systemImage: "bell.badge",
                                            description: Text("Tap + to add one."))
                }
            }
            .sheet(item: $editing) { h in
                HabitEditor(habit: h) { updated in store.update(updated) }
            }
            .sheet(isPresented: $isNew) {
                HabitEditor(habit: Habit(name: "", days: [])) { new in store.add(new) }
            }
        }
    }
}

struct HabitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var habit: Habit
    var onSave: (Habit) -> Void
    private let names = Calendar.current.shortWeekdaySymbols

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Gym", text: $habit.name)
                }
                Section("Days") {
                    ForEach(1...7, id: \.self) { d in
                        Button {
                            if habit.days.contains(d) { habit.days.remove(d) } else { habit.days.insert(d) }
                        } label: {
                            HStack {
                                Text(names[d - 1])
                                Spacer()
                                if habit.days.contains(d) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                }
                Section("Time") {
                    DatePicker("Time", selection: Binding(
                        get: {
                            Calendar.current.date(bySettingHour: habit.hour, minute: habit.minute, second: 0, of: .now) ?? .now
                        },
                        set: { newDate in
                            let c = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                            habit.hour = c.hour ?? habit.hour
                            habit.minute = c.minute ?? habit.minute
                        }
                    ), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                }
            }
            .navigationTitle(habit.name.isEmpty ? "New Reminder" : "Edit Reminder")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(habit)
                        dismiss()
                    }
                    .disabled(habit.name.trimmingCharacters(in: .whitespaces).isEmpty || habit.days.isEmpty)
                }
            }
        }
    }
}
