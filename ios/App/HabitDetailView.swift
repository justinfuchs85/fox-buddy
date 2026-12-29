import SwiftUI
import FoxBuddyKit

/// One habit: its streak, its best, freezes in hand, milestones, and the last 16 weeks as a calendar.
struct HabitDetailView: View {
    @EnvironmentObject var den: DenModel
    let habitID: String

    var body: some View {
        if let habit = den.ledger.habits.first(where: { $0.id == habitID }) {
            let s = Streak.of(habit, in: den.ledger, today: den.today)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 12) {
                        stat("\(s.current)", s.current == 1 ? "day in a row" : "days in a row", "flame.fill", .foxOrange)
                        stat("\(s.best)", "best run", "trophy.fill", Color(red: 1, green: 0.82, blue: 0.3))
                        stat("\(s.freezes)", s.freezes == 1 ? "freeze" : "freezes", "snowflake", Color(red: 0.6, green: 0.85, blue: 1))
                    }
                    Text(freezeLine(s)).font(.footnote).foregroundStyle(.white.opacity(0.65))

                    VStack(alignment: .leading, spacing: 10) {
                        Text("The last 16 weeks").font(.headline)
                        HabitCalendar(days: den.ledger.calendar(habit, weeks: 16, today: den.today), colour: Color.meter(habit.meter))
                        legend(Color.meter(habit.meter))
                    }
                    .padding(16)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Milestones").font(.headline)
                        HStack(spacing: 10) {
                            ForEach(Streak.milestoneDays, id: \.self) { m in
                                let got = s.milestones.contains(m)
                                VStack(spacing: 6) {
                                    Image(systemName: got ? "rosette" : "circle.dashed")
                                        .font(.system(size: 30, weight: .semibold))
                                        .foregroundStyle(got ? Color.meter(habit.meter) : .white.opacity(0.25))
                                    Text("\(m) days").font(.caption.weight(.semibold))
                                        .foregroundStyle(got ? .white : .white.opacity(0.4))
                                }
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(m) days in a row, \(got ? "reached" : "not yet")")
                            }
                        }
                    }
                    .padding(16)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .padding(20)
            }
            .background(DenBackground().ignoresSafeArea())
            .navigationTitle(habit.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { HabitEditor(habit: habit) } label: { Text("Edit") }
                }
            }
        }
    }

    private func freezeLine(_ s: Streak) -> String {
        if s.freezes > 0 { return "A missed day uses a freeze instead of ending the streak. You earn one every \(Streak.freezeEvery) days in a row, and can hold \(Streak.maxFreezes)." }
        let left = Streak.freezeEvery - s.current % Streak.freezeEvery
        return "\(left) more \(left == 1 ? "day" : "days") in a row earns a freeze, which covers a missed day so the streak keeps going."
    }

    private func stat(_ n: String, _ label: String, _ symbol: String, _ c: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(c)
            Text(n).font(.title.bold().monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func legend(_ c: Color) -> some View {
        HStack(spacing: 14) {
            key(c, "Done"); key(c.opacity(0.4), "Some"); key(.white.opacity(0.08), "Missed")
            Label("Freeze", systemImage: "snowflake").font(.caption2).foregroundStyle(.white.opacity(0.65))
            Label("Rest", systemImage: "moon.zzz").font(.caption2).foregroundStyle(.white.opacity(0.65))
        }
    }
    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 3).fill(c).frame(width: 11, height: 11); Text(t).font(.caption2).foregroundStyle(.white.opacity(0.65)) }
    }
}

/// A square per day, a column per week (Sunday at the top).
struct HabitCalendar: View {
    let days: [CalendarDay]
    let colour: Color

    var body: some View {
        let weeks = stride(from: 0, to: days.count, by: 7).map { Array(days[$0..<min($0 + 7, days.count)]) }
        HStack(alignment: .top, spacing: 4) {
            ForEach(weeks.indices, id: \.self) { i in
                VStack(spacing: 4) { ForEach(weeks[i]) { square($0) } }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(days.filter { $0.kind == .done }.count) days done in the last 16 weeks")
    }

    @ViewBuilder private func square(_ d: CalendarDay) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3, style: .continuous)
        ZStack {
            switch d.kind {
            case .before: shape.fill(.clear)
            case .missed: shape.fill(.white.opacity(0.08))
            case .partial: shape.fill(colour.opacity(0.25 + 0.4 * d.completion))
            case .done: shape.fill(colour)
            case .today: shape.stroke(colour, lineWidth: 1.5)
            case .frozen: shape.fill(Color(red: 0.6, green: 0.85, blue: 1).opacity(0.25)); Image(systemName: "snowflake").font(.system(size: 8)).foregroundStyle(Color(red: 0.6, green: 0.85, blue: 1))
            case .rest: shape.fill(.white.opacity(0.04)); Image(systemName: "moon.zzz").font(.system(size: 7)).foregroundStyle(.white.opacity(0.45))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// The banner when a streak reaches 7, 30, 100 or 365 days.
struct MilestoneBanner: View {
    let habit: Habit
    let days: Int
    var dismiss: () -> Void
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "rosette").font(.system(size: 34, weight: .semibold)).foregroundStyle(Color.meter(habit.meter))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(days) days of \(habit.name)!").font(.headline)
                Text(days >= 30 ? "That's not a streak, that's a habit." : "A whole week in a row. He's impressed.").font(.subheadline).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).accessibilityLabel("Close")
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.meter(habit.meter).opacity(0.5), lineWidth: 1))
        .padding(.horizontal, 16)
    }
}
