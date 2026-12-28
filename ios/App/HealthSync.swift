import Foundation
import HealthKit
import FoxBuddyKit

/// Reads steps, exercise minutes and sleep from Apple Health. Read only: the den never writes to Health,
/// and what it reads stays on this iPhone (only "a habit's amount that day" is kept, in the den's file).
final class HealthSync {
    enum State: Equatable { case unknown, unavailable, notAsked, allowed }

    private let store = HKHealthStore()
    var onChange: (() -> Void)?

    private var readTypes: Set<HKObjectType> {
        [HKQuantityType(.stepCount), HKQuantityType(.appleExerciseTime), HKCategoryType(.sleepAnalysis)]
    }

    /// Apple Health never says whether reading was allowed (on purpose), only whether we've asked.
    var state: State {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        return UserDefaults.standard.bool(forKey: "healthAsked") ? .allowed : .notAsked
    }

    func requestAccess() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes)
            UserDefaults.standard.set(true, forKey: "healthAsked")
        } catch {
            UserDefaults.standard.set(false, forKey: "healthAsked")
        }
    }

    /// New steps wake the app now and then (at most hourly), so the widget keeps up without opening the app.
    func watchInBackground() {
        guard state == .allowed else { return }
        for type in [HKQuantityType(.stepCount), HKQuantityType(.appleExerciseTime)] {
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, _ in }
            let q = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, done, _ in
                self?.onChange?(); done()
            }
            store.execute(q)
        }
    }

    /// The last `days` days of each Health habit's amount: day -> habit id -> value.
    func lastDays(_ days: Int, habits: [Habit]) async -> [Day: [String: Double]] {
        guard state == .allowed, !habits.isEmpty else { return [:] }
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -(days - 1), to: cal.startOfDay(for: Date())) ?? Date()
        var out: [Day: [String: Double]] = [:]
        for h in habits {
            let values: [Day: Double]
            switch h.source {
            case .steps: values = await dailySum(.stepCount, unit: .count(), from: start)
            case .exerciseMinutes: values = await dailySum(.appleExerciseTime, unit: .minute(), from: start)
            case .sleepHours: values = await sleepHours(from: start)
            case .tap: continue
            }
            for (d, v) in values { out[d, default: [:]][h.id] = v }
        }
        return out
    }

    private func dailySum(_ id: HKQuantityTypeIdentifier, unit: HKUnit, from start: Date) async -> [Day: Double] {
        let cal = Calendar.current
        let pred = HKQuery.predicateForSamples(withStart: start, end: nil)
        let q = HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(id), predicate: pred),
            options: .cumulativeSum, anchorDate: cal.startOfDay(for: start), intervalComponents: DateComponents(day: 1))
        guard let result = try? await q.result(for: store) else { return [:] }
        var out: [Day: Double] = [:]
        result.enumerateStatistics(from: start, to: Date()) { s, _ in
            if let sum = s.sumQuantity() { out[Day(s.startDate)] = sum.doubleValue(for: unit) }
        }
        return out
    }

    /// Hours asleep, counted for the day you woke up: anything asleep between 6 PM the evening before and
    /// noon. A watch and a phone both logging the same night is counted once (overlaps are merged).
    private func sleepHours(from start: Date) async -> [Day: Double] {
        let cal = Calendar.current
        let from = cal.date(byAdding: .hour, value: -6, to: start) ?? start
        let pred = HKQuery.predicateForSamples(withStart: from, end: nil)
        let q = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: pred)],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await q.result(for: store) else { return [:] }
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        var nights: [Day: [(Date, Date)]] = [:]
        for s in samples where asleep.contains(s.value) {
            var wake = s.endDate
            if cal.component(.hour, from: wake) >= 18 { wake = cal.date(byAdding: .day, value: 1, to: wake) ?? wake }   // fell asleep after 6 PM
            nights[Day(wake), default: []].append((s.startDate, s.endDate))
        }
        var out: [Day: Double] = [:]
        for (day, spans) in nights {
            var total: TimeInterval = 0, cur: (Date, Date)? = nil
            for sp in spans.sorted(by: { $0.0 < $1.0 }) {
                if let c = cur, sp.0 <= c.1 { cur = (c.0, max(c.1, sp.1)) }
                else { if let c = cur { total += c.1.timeIntervalSince(c.0) }; cur = sp }
            }
            if let c = cur { total += c.1.timeIntervalSince(c.0) }
            out[day] = total / 3600
        }
        return out
    }
}
