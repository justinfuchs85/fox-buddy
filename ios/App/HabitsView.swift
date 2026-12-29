import SwiftUI
import FoxBuddyKit

/// Your habits: turn them on and off, set what a full day is, and add your own.
struct HabitsView: View {
    @EnvironmentObject var den: DenModel
    @Environment(\.dismiss) private var dismiss
    @State private var adding = false
    @State private var notify = PieceNotifications.on
    /// Close settings and run the tour of the den again.
    var onTour: () -> Void = {}

    var body: some View {
        NavigationStack {
            List {
                ForEach(Meter.allCases, id: \.self) { m in
                    let hs = den.ledger.habits.filter { $0.meter == m }
                    if !hs.isEmpty {
                        Section(m.title) {
                            ForEach(hs) { h in NavigationLink { HabitEditor(habit: h) } label: { row(h) } }
                        }
                    }
                }
                Section {
                    Button { adding = true } label: { Label("Add a Habit", systemImage: "plus") }
                }
                Section("Apple Health") {
                    Text("Steps, exercise and sleep are read from Apple Health on this iPhone. Fox Buddy never writes to Health and never sends your health data anywhere. To change what it can read: Settings › Apps › Health › Data Access & Devices › Fox Buddy.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if den.healthState == .notAsked {
                        Button("Connect Apple Health") { Task { await den.connectHealth() } }
                    }
                }
                Section {
                    Toggle("Tell me when something new is drawn in", isOn: Binding(
                        get: { notify },
                        set: { on in
                            if on { Task { notify = await PieceNotifications.turnOn(); den.scheduleHeadsUp() } }
                            else { notify = false; PieceNotifications.on = false; den.scheduleHeadsUp() }
                        }))
                } footer: {
                    Text("A notification at 8 in the morning after a good day adds something to his room. Nothing else.")
                }
                Section {
                    Button("Take the tour again") { onTour() }
                }
                Section("How his vitals work") {
                    Text("Each vital fades a little every day and rises with what you do, and never reaches zero. A full day counts once, however far past the goal you go. One good day brings him most of the way back, and rest days don't count against him.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.fgSurface)
            .listRowBackground(Color.fgRaised)
            .navigationTitle("Habits")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $adding) {
                NavigationStack {
                    HabitEditor(habit: Habit(id: UUID().uuidString, name: "", meter: .spirit, source: .tap, target: 1, symbol: "star.fill"), isNew: true)
                }
                .environmentObject(den)
            }
        }
    }

    private func row(_ h: Habit) -> some View {
        HStack {
            Image(systemName: h.symbol).foregroundStyle(Color.meter(h.meter)).frame(width: 26)
            Text(h.name)
            Spacer()
            if !h.active { Text("Off").foregroundStyle(.secondary) }
        }
    }
}

struct HabitEditor: View {
    @EnvironmentObject var den: DenModel
    @Environment(\.dismiss) private var dismiss
    @State var habit: Habit
    var isNew = false

    private let symbols = ["star.fill", "book.fill", "drop.fill", "heart.fill", "leaf.fill", "figure.mind.and.body",
                           "fork.knife", "pills.fill", "pencil", "music.note", "dog.fill", "sun.max.fill", "phone.down.fill", "checkmark.seal.fill"]

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $habit.name)
                Toggle("On", isOn: $habit.active)
            }
            if habit.source == .tap {
                Section("Feeds his") {
                    Picker("Vital", selection: $habit.meter) {
                        ForEach([Meter.spirit, .focus, .energy, .rest], id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("A full day is") {
                    Stepper(habit.target <= 1 ? "Done once" : "\(Int(habit.target)) \(habit.unit.isEmpty ? "times" : habit.unit)",
                            value: $habit.target, in: 1...20, step: 1)
                    if habit.target > 1 { TextField("Unit (glasses, pages…)", text: $habit.unit) }
                }
                Section("Icon") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 12) {
                        ForEach(symbols, id: \.self) { s in
                            Image(systemName: s).font(.title3)
                                .foregroundStyle(habit.symbol == s ? Color.meter(habit.meter) : .secondary)
                                .frame(width: 36, height: 36)
                                .background(habit.symbol == s ? Color.meter(habit.meter).opacity(0.18) : .clear, in: Circle())
                                .onTapGesture { habit.symbol = s }
                                .accessibilityAddTraits(habit.symbol == s ? .isSelected : [])
                        }
                    }
                }
            } else {
                Section("A full day is") {
                    switch habit.source {
                    case .steps: Stepper("\(Int(habit.target).formatted()) steps", value: $habit.target, in: 1000...30000, step: 500)
                    case .exerciseMinutes: Stepper("\(Int(habit.target)) minutes", value: $habit.target, in: 5...180, step: 5)
                    case .sleepHours: Stepper("\(habit.target.formatted(.number.precision(.fractionLength(1)))) hours", value: $habit.target, in: 5...10, step: 0.5)
                    case .tap: EmptyView()
                    }
                }
            }
            if !isNew, habit.source == .tap {
                Section { Button("Delete Habit", role: .destructive) { den.delete(habit); dismiss() } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.fgSurface)
        .navigationTitle(isNew ? "New habit" : habit.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(isNew ? "Add" : "Save") { den.save(habit); dismiss() }
                    .disabled(habit.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if isNew { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
