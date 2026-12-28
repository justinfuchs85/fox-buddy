import Foundation
import SwiftUI
import WidgetKit
import FoxBuddyKit

/// The den's state for the app: the ledger, today's vitals and his look. Every change goes through here, so
/// the file, the widget and the screen stay in step.
@MainActor
final class DenModel: ObservableObject {
    @Published private(set) var ledger: Ledger
    @Published private(set) var vitals = Vitals()
    @Published private(set) var look = FoxLook(mood: "awake", line: "", low: nil)
    @Published var healthState: HealthSync.State = .unknown
    @Published var onboarded: Bool { didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") } }
    /// A clip for the fox to play once (a little celebration when a habit fills up).
    @Published var celebrate: String? = nil

    let store = LedgerStore.shared()
    let health = HealthSync()
    var today: Day { Day(Date()) }

    init() {
        ledger = store.load()
        onboarded = UserDefaults.standard.bool(forKey: "onboarded")
        recompute()
        health.onChange = { [weak self] in Task { await self?.syncHealth() } }
    }

    func recompute() {
        vitals = VitalsEngine.vitals(ledger, on: today)
        look = FoxLook.from(vitals, hour: Calendar.current.component(.hour, from: Date()))
    }

    private func change(_ edit: (inout Ledger) -> Void) {
        ledger = store.update(edit)
        recompute()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Back in the app: read the file again (the widget may have logged something), then Apple Health.
    func refresh() {
        ledger = store.load(); recompute()
        Task { await syncHealth() }
    }

    func syncHealth() async {
        healthState = health.state
        guard health.state == .allowed else { return }
        let found = await health.lastDays(14, habits: ledger.activeHabits.filter(\.fromHealth))
        guard !found.isEmpty else { return }
        change { l in for (day, values) in found { for (id, v) in values { l.set(id, on: day, to: v) } } ; l.trim() }
    }

    func connectHealth() async {
        await health.requestAccess()
        healthState = health.state
        health.watchInBackground()
        await syncHealth()
    }

    // MARK: habits

    func tap(_ habit: Habit) {
        let before = ledger.completion(habit, on: today)
        change { $0.tapCycle(habit, on: today) }
        if before < 1, ledger.completion(habit, on: today) >= 1 {
            celebrate = ["tap_disco_idle", "tap_floss_idle", "tap_dab_idle", "tap_zoomies_idle"].randomElement()
            Task { try? await Task.sleep(for: .seconds(4)); celebrate = nil }       // so the next one plays too
        }
    }
    func setRestDay(_ on: Bool) { change { $0.setRestDay(today, on) } }
    var isRestDay: Bool { ledger.isRestDay(today) }

    func save(_ habit: Habit) {
        change { l in
            if let i = l.habits.firstIndex(where: { $0.id == habit.id }) { l.habits[i] = habit } else { l.habits.append(habit) }
        }
        if habit.fromHealth { Task { await syncHealth() } }
    }
    func delete(_ habit: Habit) { change { $0.habits.removeAll { $0.id == habit.id } } }

    func progressText(_ habit: Habit) -> String {
        let a = ledger.amount(habit.id, on: today)
        switch habit.source {
        case .steps: return "\(a.formatted(.number.precision(.fractionLength(0)))) of \(habit.target.formatted(.number.precision(.fractionLength(0)))) steps"
        case .exerciseMinutes: return "\(Int(a)) of \(Int(habit.target)) min"
        case .sleepHours: return a == 0 ? "No sleep logged last night" : "\(a.formatted(.number.precision(.fractionLength(1)))) of \(habit.target.formatted(.number.precision(.fractionLength(0)))) h last night"
        case .tap: return habit.target <= 1 ? (a >= 1 ? "Done" : "Not yet") : "\(Int(a)) of \(Int(habit.target)) \(habit.unit)"
        }
    }
}
