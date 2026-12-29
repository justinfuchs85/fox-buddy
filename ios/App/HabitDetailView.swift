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
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 0) {
                        stat("\(s.current)", s.current == 1 ? "Day in a row" : "Days in a row")
                        divider
                        stat("\(s.best)", "Best run")
                        divider
                        stat("\(s.freezes)", s.freezes == 1 ? "Freeze" : "Freezes")
                    }
                    .padding(.vertical, 4)
                    Text(freezeLine(s)).font(.fgBodySmall).foregroundStyle(Color.fgMuted).padding(.top, 14)
                        .fixedSize(horizontal: false, vertical: true)

                    RuledHeader(title: "The last 16 weeks").padding(.top, 36)
                    HabitCalendar(days: den.ledger.calendar(habit, weeks: 16, today: den.today)).padding(.top, 16)
                    legend.padding(.top, 12)

                    RuledHeader(title: "Milestones").padding(.top, 36)
                    HStack(spacing: 10) {
                        ForEach(Streak.milestoneDays, id: \.self) { m in
                            let got = s.milestones.contains(m)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("\(m)").font(.fgStat).tracking(-0.6).monospacedDigit()
                                    .foregroundStyle(got ? Color.fgInk : Color.fgLineStrong)
                                Text("days").font(.fgCaption).foregroundStyle(got ? Color.fgSageText : Color.fgLineStrong)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 6).fill(got ? Color.fgSageSoft : Color.fgSunk))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(m) days in a row, \(got ? "reached" : "not yet")")
                        }
                    }
                    .padding(.top, 16)
                }
                .padding(20)
            }
            .background(Color.fgSurface.ignoresSafeArea())
            .navigationTitle(habit.name)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { HabitEditor(habit: habit) } label: { Text("Edit").font(.fg(16, .bold)) }
                }
            }
        }
    }

    private var divider: some View { Rectangle().fill(Color.fgLine).frame(width: 1, height: 54).padding(.horizontal, 14) }

    private func freezeLine(_ s: Streak) -> String {
        if s.freezes > 0 { return "A missed day uses a freeze instead of ending the streak. You earn one every \(Streak.freezeEvery) days in a row and can hold \(Streak.maxFreezes)." }
        let left = Streak.freezeEvery - s.current % Streak.freezeEvery
        return "\(left) more \(left == 1 ? "day" : "days") in a row earns a freeze, which covers a missed day so the streak keeps going."
    }

    private func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n).font(.fg(40, .bold, relativeTo: .largeTitle)).tracking(-1.6).monospacedDigit().foregroundStyle(Color.fgInk)
            Text(label).font(.fgCaption).foregroundStyle(Color.fgMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            key(Color.fgSage, "Done"); key(Color.fgSage.opacity(0.45), "Some"); key(Color.fgSunk, "Missed")
            Label("Freeze", systemImage: "snowflake").labelStyle(Tight())
            Label("Rest", systemImage: "moon.zzz").labelStyle(Tight())
        }
        .font(.fgCaption).foregroundStyle(Color.fgMuted)
    }
    private func key(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 10); Text(t) }
    }
}

struct Tight: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 4) { c.icon; c.title } }
}

/// A square per day, a column per week (Sunday at the top).
struct HabitCalendar: View {
    let days: [CalendarDay]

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
        let shape = RoundedRectangle(cornerRadius: 2)
        ZStack {
            switch d.kind {
            case .before: shape.fill(.clear)
            case .missed: shape.fill(Color.fgSunk)
            case .partial: shape.fill(Color.fgSage.opacity(0.2 + 0.4 * d.completion))
            case .done: shape.fill(Color.fgSage)
            case .today: shape.stroke(Color.fgInk, lineWidth: 1.2)
            case .frozen: shape.fill(Color.fgSunk); Image(systemName: "snowflake").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.fgSageText)
            case .rest: shape.fill(Color.fgSunk); Image(systemName: "moon.zzz").font(.system(size: 7)).foregroundStyle(Color.fgMuted)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Shown when a streak reaches 7, 30, 100 or 365 days: a raised panel with a square tag and one sentence.
struct MilestoneBanner: View {
    @EnvironmentObject var den: DenModel
    let habit: Habit
    let days: Int
    var dismiss: () -> Void
    var body: some View {
        let page = den.pageNow
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                SquareTag(text: "Milestone", tone: .coral)
                Text("\(days) days of \(habit.name.lowercased()) in a row.").font(.fgHeading2).tracking(-0.3).foregroundStyle(Color.fgInk)
                Text(days >= 30 ? "At this point it's a habit, not a streak." : "A full week. He noticed.")
                    .font(.fgBodySmall).foregroundStyle(Color.fgMuted)
                TellSomeone(prompt: Milestones.tellSomeone(days: days),
                            card: ShareCard(page: page, title: "\(days) days of \(habit.name.lowercased())", subtitle: "In a row, in Narmeset's den."),
                            message: "\(days) days of \(habit.name.lowercased()) in a row.")
                    .padding(.top, 4)
            }
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Color.fgMuted).accessibilityLabel("Close")
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.fgRaised))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.fgLine, lineWidth: 1))
        .padding(.horizontal, 16)
    }
}
