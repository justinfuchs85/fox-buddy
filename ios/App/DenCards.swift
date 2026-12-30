import SwiftUI
import FoxBuddyKit

// The den without scores: his journal, his weekly ask, his Sunday letter, and what each thing in his room
// means when you tap it. Words and real counts, no percentages.

/// Today's journal entry, and the occasional notable line under it.
struct JournalCard: View {
    @EnvironmentObject var den: DenModel
    var onEarlier: () -> Void

    var body: some View {
        let e = den.journal
        VStack(alignment: .leading, spacing: 0) {
            Text("His journal, today").font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
            Text(e.text)
                .font(.fg(17, .semibold, relativeTo: .body)).foregroundStyle(Color.fgInk)
                .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .contentTransition(.opacity).animation(.easeInOut(duration: 0.3), value: e.text)
            if let n = e.notable {
                Rectangle().fill(Color.fgLine).frame(height: 1).padding(.top, 14)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle().fill(Color.fgSage).frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
                    Text(n).font(.fg(14, .semibold, relativeTo: .subheadline)).foregroundStyle(Color.fgSageText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 12)
            }
            Button("Earlier entries", action: onEarlier)
                .buttonStyle(DraftedButtonStyle(kind: .link)).padding(.top, 14)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.fgRaised))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.fgLine, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// "A letter from him": shown from Sunday evening until it's read.
struct LetterPrompt: View {
    var letter: Letter
    var open: () -> Void
    var body: some View {
        Button(action: open) {
            HStack(spacing: 14) {
                Image(systemName: "envelope").font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.fgInk)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 2).fill(Color.fgSunk))
                VStack(alignment: .leading, spacing: 2) {
                    Text("He wrote you a letter").font(.fg(16, .heavy, relativeTo: .headline)).foregroundStyle(Color.fgInk)
                    Text("About your week. It's short.").font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                }
                Spacer()
                Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.fgInk)
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.fgSageSoft))
            .overlay(DraftedEdges().stroke(Color.fgLineStrong, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens his letter about your week")
    }
}

/// This week's ask: what he'd like, what it takes, and how far along it is.
struct AskCard: View {
    @EnvironmentObject var den: DenModel
    var body: some View {
        if let a = den.ask, let h = den.askHabit {
            let n = den.askProgress
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: a.done ? "checkmark" : h.symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(a.done ? Color.fgSurface : Color.fgInk)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 12).fill(a.done ? Color.fgSage : Color.fgSunk))
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.done ? (a.piece.map { "He got his \($0.thing)" } ?? "You did what he asked") : (a.piece?.wish ?? "He'd just like to see it"))
                        .font(.fg(16, .heavy, relativeTo: .headline)).foregroundStyle(Color.fgInk)
                    Text(a.done ? "\(h.askLine(a.times)), done. Next week he'll ask for something else." : "\(h.askLine(a.times)) this week. Until Sunday.")
                        .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !a.done {
                        HStack(spacing: 6) {
                            ForEach(0..<a.times, id: \.self) { i in
                                if i < n { Circle().fill(Color.fgSage).frame(width: 14, height: 14) }
                                else { Circle().strokeBorder(Color.fgLineStrong, lineWidth: 2).frame(width: 14, height: 14) }
                            }
                            Text(n >= a.times ? "There" : "\(a.times - n) to go")
                                .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted).padding(.leading, 4)
                        }
                        .padding(.top, 6)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(n) of \(a.times) done")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.fgLineStrong, lineWidth: 1))
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: the things in his room

extension Meter: @retroactive Identifiable { public var id: String { rawValue } }

extension Meter {
    /// What fills it, in a sentence.
    var fedBy: String {
        switch self {
        case .energy: return "Moving fills it: walks and exercise. A few days off and it empties, slowly."
        case .rest: return "Sleep makes it. Short nights flatten it, one at a time."
        case .spirit: return "The good stuff fills it: reading, water, family, whatever you've added here."
        case .focus: return "Focus keeps it tidy. Days without it pile up on the desk."
        }
    }
    var thingName: String {
        switch self { case .energy: return "bowl"; case .rest: return "bed"; case .spirit: return "plant"; case .focus: return "desk" }
    }
    /// "His bowl's heaped", by level.
    func state(_ level: Int) -> String {
        switch (self, level) {
        case (.energy, 0): return "His bowl's empty"
        case (.energy, 1): return "A few bites left in his bowl"
        case (.energy, 2): return "His bowl's half full"
        case (.energy, _): return "His bowl's heaped"
        case (.rest, 0): return "His bed's squashed flat"
        case (.rest, 1): return "His bed's a bit lumpy"
        case (.rest, 2): return "His bed's plump"
        case (.rest, _): return "His bed's made, pillow and all"
        case (.spirit, 0): return "His plant's wilting"
        case (.spirit, 1): return "His plant's a sprout"
        case (.spirit, 2): return "His plant has a bud"
        case (.spirit, _): return "His plant's in bloom"
        case (.focus, 0): return "His desk's a mess"
        case (.focus, 1): return "His desk's cluttered"
        case (.focus, 2): return "His desk's tidy"
        case (.focus, _): return "His desk's tidy, lamp on"
        }
    }
    /// His remark, by level.
    func remark(_ level: Int) -> String {
        switch (self, level >= 2) {
        case (.energy, true): return "He's been eating well. Burps occasionally. Won't apologise."
        case (.energy, false): return "He's been rationing. Dramatically."
        case (.rest, true): return "He's well rested. Insufferably so."
        case (.rest, false): return "He's been sleeping on the floor. He says it's fine. It's not fine."
        case (.spirit, true): return "He's been humming. Badly, but happily."
        case (.spirit, false): return "He's been talking to the plant. The plant isn't talking back."
        case (.focus, true): return "He's organised his pencils by length."
        case (.focus, false): return "He's lost a pencil. It's behind his ear."
        }
    }
}

/// Tap the bowl, bed, plant or desk: what it means, the habits behind it, and their last four weeks.
struct ObjectSheet: View {
    @EnvironmentObject var den: DenModel
    var meter: Meter

    var body: some View {
        let level = DenLevel.of(den.vitals[meter] ?? 0)
        let habits = den.ledger.activeHabits.filter { $0.meter == meter }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    Image("den-\(meter.thingName)-\(level)").resizable().scaledToFit()
                        .frame(width: 76, height: 56)
                        .padding(4)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.fgSunk))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(meter.state(level)).font(.fg(22, .heavy, relativeTo: .title2)).foregroundStyle(Color.fgInk)
                        Text(meter.fedBy).font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if habits.isEmpty {
                    Text("None of your habits fill his \(meter.thingName) yet. You can add one in Habits and settings.")
                        .font(.fgBody).foregroundStyle(Color.fgMuted).padding(.top, 24)
                }
                ForEach(habits) { h in
                    let s = Streak.of(h, in: den.ledger, today: den.today)
                    HStack(alignment: .firstTextBaseline) {
                        Text(h.name).font(.fg(16, .heavy, relativeTo: .headline)).foregroundStyle(Color.fgInk)
                        Spacer()
                        Text(s.current > 0 ? "\(s.current) \(s.current == 1 ? "day" : "days") running · longest \(s.best)" : "Longest run \(s.best)")
                            .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                    }
                    .padding(.top, 26)
                    FourWeeks(habit: h).padding(.top, 10)
                }
                if !habits.isEmpty {
                    Text("The last four weeks, oldest at the top. Filled: you did it. Ringed: today, still open.")
                        .font(.fg(12, .semibold, relativeTo: .caption)).foregroundStyle(Color.fgMuted).padding(.top, 12)
                }
                Rectangle().fill(Color.fgLine).frame(height: 1).padding(.top, 22)
                Text(meter.remark(level)).font(.fg(15, .semibold, relativeTo: .body)).foregroundStyle(Color.fgInk)
                    .padding(.top, 16)
            }
            .padding(20)
        }
        .background(Color.fgRaised.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

/// 28 dots: the last four weeks of one habit, a row a week, today last.
struct FourWeeks: View {
    @EnvironmentObject var den: DenModel
    var habit: Habit
    var body: some View {
        let days = (0..<28).map { den.today.adding($0 - 27) }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7), spacing: 8) {
            ForEach(days, id: \.self) { d in
                let done = den.ledger.completion(habit, on: d) >= 1, isToday = d == den.today
                ZStack {
                    if done { Circle().fill(Color.fgSage) }
                    else if isToday { Circle().strokeBorder(Color.fgInk, lineWidth: 2) }
                    else if d < den.ledger.started { Circle().fill(Color.clear) }
                    else { Circle().strokeBorder(Color.fgLine, lineWidth: 2) }
                }
                .frame(width: 16, height: 16)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(habit.name): \(days.filter { den.ledger.completion(habit, on: $0) >= 1 }.count) of the last 28 days")
    }
}

// MARK: letters and earlier entries

struct LetterView: View {
    @EnvironmentObject var den: DenModel
    @Environment(\.dismiss) private var dismiss
    var letter: Letter
    @State private var share: SketchPage?

    var body: some View {
        let week = Day(key: letter.week) ?? den.today
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(SquareButtonStyle()).accessibilityLabel("Close")
                Spacer()
                Text("The week of \(week.date().formatted(.dateTime.month(.wide).day()))")
                    .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let p = letter.piece {
                        VStack(alignment: .leading, spacing: 8) {
                            GeometryReader { g in RoomLayers(pieces: Array(RoomPiece.allCases.prefix(through: RoomPiece.allCases.firstIndex(of: p) ?? 0)), size: g.size) }
                                .aspectRatio(393 / 290, contentMode: .fit)
                                .padding(8)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.fgSunk))
                                .accessibilityLabel("His room, with the new \(p.thing)")
                            Text("New this week: his \(p.thing)").font(.fg(12, .bold, relativeTo: .caption)).foregroundStyle(Color.fgMuted)
                        }
                        .padding(.bottom, 8)
                    }
                    Text("Dear you,").font(.fg(20, .heavy, relativeTo: .title3)).foregroundStyle(Color.fgInk)
                    ForEach(Array(letter.paragraphs.enumerated()), id: \.offset) { _, p in
                        Text(p).font(.fg(16, .medium, relativeTo: .body)).foregroundStyle(Color.fgInk)
                            .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Narmeset").font(.fg(16, .heavy, relativeTo: .body)).foregroundStyle(Color.fgInk).padding(.top, 6)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.fgRaised))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.fgLine, lineWidth: 1))
                .padding(.top, 16)
            }
            Button("Keep it in the sketchbook") { dismiss() }
                .buttonStyle(DraftedButtonStyle(kind: .primary)).padding(.top, 14)
            Text("All his letters are in the sketchbook.").font(.fg(12, .semibold, relativeTo: .caption)).foregroundStyle(Color.fgMuted).padding(.top, 8)
        }
        .padding(20)
        .background(Color.fgSurface.ignoresSafeArea())
        .onAppear { den.markRead(letter) }
    }
}

struct EarlierEntries: View {
    @EnvironmentObject var den: DenModel
    var body: some View {
        List {
            ForEach(Journal.entries(den.ledger, before: den.today, count: 14), id: \.day) { e in
                VStack(alignment: .leading, spacing: 6) {
                    Text(e.day == den.today.adding(-1) ? "Yesterday" : e.day.date().formatted(.dateTime.weekday(.wide).month().day()))
                        .font(.fg(13, .bold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                    Text(e.text).font(.fg(15, .semibold, relativeTo: .body)).foregroundStyle(Color.fgInk)
                    if let n = e.notable { Text(n).font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgSageText) }
                }
                .padding(.vertical, 6)
                .listRowBackground(Color.fgRaised)
            }
            if !den.allLetters.isEmpty {
                Section("His letters") {
                    ForEach(den.allLetters) { l in
                        NavigationLink {
                            LetterView(letter: l)
                        } label: {
                            Text("The week of \((Day(key: l.week) ?? den.today).date().formatted(.dateTime.month(.wide).day()))")
                                .font(.fg(15, .semibold, relativeTo: .body)).foregroundStyle(Color.fgInk)
                        }
                        .listRowBackground(Color.fgRaised)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.fgSurface)
        .navigationTitle("His journal")
    }
}
