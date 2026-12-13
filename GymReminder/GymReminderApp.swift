import SwiftUI
import UserNotifications
import AudioToolbox
import AVFoundation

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
    @State private var showSettings = false
    @State private var showManage = false
    @State private var showQuickAdd = false
    @State private var quickDraft: Habit?
    @State private var pendingQuickDraft: Habit?
    @State private var selectedDate = Date()
    @AppStorage("accentHex") private var accentHex: String = Theme.defaultAccentHex
    private let names = Calendar.current.shortWeekdaySymbols

    private var accent: Color { Color(hex: accentHex) }

    private var weekDates: [Date] {
        var cal = Calendar.current
        cal.firstWeekday = 1 // Sunday
        let today = Date()
        let weekday = cal.component(.weekday, from: today)
        let startOfWeek = cal.date(byAdding: .day, value: -(weekday - 1), to: cal.startOfDay(for: today))!
        return (0..<7).map { cal.date(byAdding: .day, value: $0, to: startOfWeek)! }
    }

    private var visibleHabits: [Habit] {
        store.habits.filter { !$0.archived }
    }

    private var doneForSelectedCount: Int {
        visibleHabits.filter { $0.done.contains(dayKey(selectedDate)) }.count
    }

    private var selectedDayLabel: String {
        if Calendar.current.isDateInToday(selectedDate) { return "today" }
        let f = DateFormatter()
        f.dateFormat = "EEEE"
        return f.string(from: selectedDate)
    }

    private var selectedWeekdayNum: Int {
        Calendar.current.component(.weekday, from: selectedDate)
    }

    // Habits scheduled on whichever day is selected in the week strip —
    // shown first and prominently. The rest still show underneath (editing
    // or deleting a habit shouldn't require hunting for the one day it runs
    // on), just visually secondary.
    private var scheduledForSelected: [Habit] {
        visibleHabits.filter { $0.days.contains(selectedWeekdayNum) }
    }

    private var otherHabits: [Habit] {
        visibleHabits.filter { !$0.days.contains(selectedWeekdayNum) }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Theme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        header

                        WeekStrip(dates: weekDates, selected: $selectedDate, habits: visibleHabits, accent: accent)

                        if visibleHabits.isEmpty {
                            emptyState
                        } else {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(selectedDayLabel == "today" ? "Today" : selectedDayLabel.capitalized)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(Theme.textSecondary)

                                if scheduledForSelected.isEmpty {
                                    Text("Nothing scheduled for \(selectedDayLabel).")
                                        .font(.subheadline)
                                        .foregroundStyle(Theme.textSecondary)
                                        .padding(.vertical, 8)
                                } else {
                                    VStack(spacing: 14) {
                                        ForEach(scheduledForSelected) { h in habitRow(h) }
                                    }
                                }
                            }

                            if !otherHabits.isEmpty {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Other reminders")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(Theme.textSecondary)
                                    VStack(spacing: 14) {
                                        ForEach(otherHabits) { h in habitRow(h) }
                                    }
                                }
                                .opacity(0.6)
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
                        .background(accent, in: Circle())
                        .shadow(color: accent.opacity(0.4), radius: 12, y: 6)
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
            .sheet(isPresented: $showSettings) {
                AppearanceSettings()
            }
            .sheet(isPresented: $showManage) {
                ManageRemindersView()
            }
            .sheet(isPresented: $showQuickAdd, onDismiss: {
                if let draft = pendingQuickDraft {
                    pendingQuickDraft = nil
                    quickDraft = draft
                }
            }) {
                QuickAddSheet(accent: accent) { draft in
                    pendingQuickDraft = draft
                }
            }
            .sheet(item: $quickDraft) { h in
                HabitEditor(habit: h) { new in store.add(new) }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Hey Aziz")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                Text(visibleHabits.isEmpty ? "Let's set up your first reminder" :
                     "\(doneForSelectedCount) of \(visibleHabits.count) done \(selectedDayLabel)")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button {
                showQuickAdd = true
            } label: {
                Image(systemName: "wand.and.stars")
                    .font(.title3)
                    .foregroundStyle(accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
            }
            .buttonStyle(.plain)
            Button {
                showManage = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.title3)
                    .foregroundStyle(accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
            }
            .buttonStyle(.plain)
            Button {
                showSettings = true
            } label: {
                Image(systemName: "paintpalette.fill")
                    .font(.title3)
                    .foregroundStyle(accent)
                    .frame(width: 40, height: 40)
                    .background(Theme.card, in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private func habitRow(_ h: Habit) -> some View {
        HabitCard(habit: h, names: names, date: selectedDate, accentHex: accentHex) {
            let wasDone = h.done.contains(dayKey(selectedDate))
            store.toggle(h.id.uuidString, on: selectedDate)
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

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "bell.badge")
                .font(.system(size: 40))
                .foregroundStyle(accent)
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

// Sunday-to-Saturday strip. Tapping a day selects it, which is what the
// habit list's checkmarks and the "done today" count then reflect — so you
// can look back (or, harmlessly, ahead) at any day of the current week.
private struct WeekStrip: View {
    let dates: [Date]
    @Binding var selected: Date
    let habits: [Habit]
    let accent: Color
    private let dayLetters = ["S", "M", "T", "W", "T", "F", "S"]

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(dates.enumerated()), id: \.offset) { idx, date in
                let isSelected = Calendar.current.isDate(date, inSameDayAs: selected)
                let isToday = Calendar.current.isDateInToday(date)
                let weekdayNum = Calendar.current.component(.weekday, from: date)
                let scheduled = habits.filter { $0.days.contains(weekdayNum) }
                let doneCount = scheduled.filter { $0.done.contains(dayKey(date)) }.count
                let allDone = !scheduled.isEmpty && doneCount == scheduled.count

                Button {
                    withAnimation(.easeOut(duration: 0.15)) { selected = date }
                } label: {
                    VStack(spacing: 8) {
                        Text(dayLetters[idx])
                            .font(.caption.bold())
                            .foregroundStyle(isSelected ? .black : Theme.textSecondary)
                        Text("\(Calendar.current.component(.day, from: date))")
                            .font(.title3.bold())
                            .foregroundStyle(isSelected ? .black : .white)
                        Circle()
                            .fill(allDone ? (isSelected ? Color.black : accent) : Color.clear)
                            .frame(width: 6, height: 6)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(isSelected ? accent : Theme.card, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(isToday && !isSelected ? accent : Color.clear, lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct HabitCard: View {
    let habit: Habit
    let names: [String]
    let date: Date
    let accentHex: String
    let onToggle: () -> Void

    private var accent: Color { Color(hex: accentHex) }
    private var done: Bool { habit.done.contains(dayKey(date)) }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: habitIcon(for: habit.name))
                .font(.title3)
                .foregroundStyle(accent)
                .frame(width: 44, height: 44)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 3) {
                Text(habit.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .strikethrough(done, color: Theme.textSecondary)
                Text(scheduleLine)
                    .font(.caption)
                    .foregroundStyle(Theme.textSecondary)
                if !habit.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(habit.notes)
                        .font(.caption2)
                        .foregroundStyle(Theme.textSecondary.opacity(0.85))
                        .lineLimit(2)
                }
            }

            Spacer()

            Button(action: onToggle) {
                Image(systemName: done ? "checkmark" : "")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(done ? Color.black : .clear)
                    .frame(width: 30, height: 30)
                    .background(done ? accent : Color.clear, in: Circle())
                    .overlay(Circle().stroke(done ? Color.clear : accent, lineWidth: 2))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
    }

    private var scheduleLine: String {
        let days = habit.days.sorted().map { String(names[$0 - 1].prefix(3)) }.joined(separator: " · ")
        let times = habit.times.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
            .map { String(format: "%02d:%02d", $0.hour, $0.minute) }
            .joined(separator: ", ")
        return "\(days) · \(times)"
    }
}

// A single text field that gets parsed (on-device, no network and no API
// key involved) into a draft reminder — name, days and time — which then
// opens in the normal editor so anything the parser missed or misread is a
// one-tap fix before it's ever saved.
private struct QuickAddSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var isThinking = false
    let accent: Color
    let onCreate: (Habit) -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 20) {
                    Text("Type it like you'd say it")
                        .font(.caption.bold())
                        .foregroundStyle(Theme.textSecondary)

                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("e.g. \"remind me to stretch every weekday at 7am\"")
                                .foregroundStyle(Theme.textSecondary.opacity(0.6))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 22)
                        }
                        TextEditor(text: $text)
                            .scrollContentBackground(.hidden)
                            .foregroundStyle(.white)
                            .padding(10)
                            .frame(height: 110)
                    }
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))

                    Text("I'll pull out the name, days and time — you still get to double-check everything before it's saved.")
                        .font(.caption)
                        .foregroundStyle(Theme.textSecondary)

                    Spacer()

                    Button {
                        isThinking = true
                        Task {
                            let draft = await SmartReminderParser.parse(text)
                            isThinking = false
                            onCreate(draft)
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isThinking {
                                ProgressView()
                                    .tint(.black)
                            }
                            Text(isThinking ? "Thinking…" : "Continue")
                                .font(.headline)
                                .foregroundStyle(.black)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(16)
                        .background(accent, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isThinking)
                    .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                }
                .padding(20)
            }
            .navigationTitle("Quick Add")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.tint(accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct HabitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var habit: Habit
    var onSave: (Habit) -> Void
    @AppStorage("accentHex") private var accentHex: String = Theme.defaultAccentHex
    private let names = Calendar.current.shortWeekdaySymbols

    private var accent: Color { Color(hex: accentHex) }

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

                        VStack(alignment: .leading, spacing: 8) {
                            Text("NOTES").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                            ZStack(alignment: .topLeading) {
                                if habit.notes.isEmpty {
                                    Text("Optional details…")
                                        .foregroundStyle(Theme.textSecondary.opacity(0.6))
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 22)
                                }
                                TextEditor(text: $habit.notes)
                                    .scrollContentBackground(.hidden)
                                    .foregroundStyle(.white)
                                    .padding(10)
                                    .frame(height: 90)
                            }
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
                                            .background(selected ? accent : Theme.card, in: Circle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("TIMES").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                                Spacer()
                                Button {
                                    habit.times.append(HabitTime(hour: 18, minute: 0))
                                } label: {
                                    Label("Add time", systemImage: "plus.circle.fill")
                                        .font(.caption.bold())
                                        .foregroundStyle(accent)
                                }
                                .buttonStyle(.plain)
                            }
                            ForEach(Array(habit.times.enumerated()), id: \.element.id) { idx, _ in
                                HStack(spacing: 10) {
                                    TimeStepper(
                                        hour: Binding(get: { habit.times[idx].hour }, set: { habit.times[idx].hour = $0 }),
                                        minute: Binding(get: { habit.times[idx].minute }, set: { habit.times[idx].minute = $0 })
                                    )
                                    if habit.times.count > 1 {
                                        Button {
                                            habit.times.remove(at: idx)
                                        } label: {
                                            Image(systemName: "minus.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(.red.opacity(0.85))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            Text("SOUND").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                            SoundPicker(soundFile: $habit.soundFile, accent: accent)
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
                                .background(accent, in: RoundedRectangle(cornerRadius: 16))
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
                    Button("Cancel") { dismiss() }.tint(accent)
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

// Horizontal row of sound choices for a reminder's notification. Tapping one
// selects it and plays a short preview so you can hear it before saving.
private struct SoundPicker: View {
    @Binding var soundFile: String?
    let accent: Color
    @State private var player: AVAudioPlayer?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(HabitSound.options, id: \.label) { option in
                    let selected = soundFile == option.file
                    Button {
                        soundFile = option.file
                        preview(option.file)
                    } label: {
                        Text(option.label)
                            .font(.subheadline.bold())
                            .foregroundStyle(selected ? .black : .white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(selected ? accent : Theme.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func preview(_ file: String?) {
        guard let file else {
            AudioServicesPlaySystemSound(1007)
            return
        }
        let name = (file as NSString).deletingPathExtension
        let ext = (file as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: name, withExtension: ext) else { return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }
}

// Reorder (drag active or archived reminders independently) and archive
// (hide a reminder from the home screen and its notifications without
// losing its history) in one place.
private struct ManageRemindersView: View {
    @ObservedObject private var store = Store.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accentHex") private var accentHex: String = Theme.defaultAccentHex
    private var accent: Color { Color(hex: accentHex) }

    private var active: [Habit] { store.habits.filter { !$0.archived } }
    private var archivedHabits: [Habit] { store.habits.filter { $0.archived } }

    var body: some View {
        NavigationStack {
            List {
                Section("Active — drag to reorder") {
                    if active.isEmpty {
                        Text("No active reminders.")
                            .foregroundStyle(Theme.textSecondary)
                            .listRowBackground(Theme.card)
                    } else {
                        ForEach(active) { h in row(h) }
                            .onMove { from, to in store.move(fromOffsets: from, toOffset: to, archived: false) }
                    }
                }

                if !archivedHabits.isEmpty {
                    Section("Archived") {
                        ForEach(archivedHabits) { h in row(h) }
                            .onMove { from, to in store.move(fromOffsets: from, toOffset: to, archived: true) }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Manage Reminders")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func row(_ h: Habit) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(h.name).foregroundStyle(.white).font(.subheadline.bold())
                Text(summary(h)).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button {
                store.setArchived(h.id, archived: !h.archived)
            } label: {
                Image(systemName: h.archived ? "arrow.uturn.backward.circle" : "archivebox")
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
        }
        .listRowBackground(Theme.card)
    }

    private func summary(_ h: Habit) -> String {
        let names = Calendar.current.shortWeekdaySymbols
        let days = h.days.sorted().map { String(names[$0 - 1].prefix(3)) }.joined(separator: " · ")
        let times = h.times.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
            .map { String(format: "%02d:%02d", $0.hour, $0.minute) }.joined(separator: ", ")
        return "\(days) · \(times)"
    }
}

// Lets the user change the app's accent color (the lime green) to whatever
// they like — a few quick presets, or a full custom picker. Stored as a hex
// string in UserDefaults via @AppStorage, read by every view that needs it.
private struct AppearanceSettings: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("accentHex") private var accentHex: String = Theme.defaultAccentHex
    private let presets = ["B4FF39", "39FFD6", "39B4FF", "FF9039", "FF3966", "B439FF", "FFFFFF"]

    private var accent: Color { Color(hex: accentHex) }
    private var colorBinding: Binding<Color> {
        Binding(get: { accent }, set: { accentHex = $0.toHex() })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 28) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("PRESETS").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                        HStack(spacing: 12) {
                            ForEach(presets, id: \.self) { hex in
                                Button {
                                    accentHex = hex
                                } label: {
                                    Circle()
                                        .fill(Color(hex: hex))
                                        .frame(width: 36, height: 36)
                                        .overlay(
                                            Circle().stroke(Color.white, lineWidth: accentHex.uppercased() == hex ? 2 : 0)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("CUSTOM").font(.caption.bold()).foregroundStyle(Theme.textSecondary)
                        ColorPicker("App accent color", selection: colorBinding, supportsOpacity: false)
                            .foregroundStyle(.white)
                            .padding(14)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    }

                    Spacer()
                }
                .padding(20)
            }
            .navigationTitle("Appearance")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.tint(accent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
