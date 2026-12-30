import SwiftUI
import FoxBuddyKit

/// The den: the day and the week, his room drawn in pencil with him in it, his four vitals, and the day's
/// habits as ruled rows. Logging one that fills sends a small dot up into the thing in his den it feeds.
struct DenView: View {
    @EnvironmentObject var den: DenModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false
    @State private var game: MinuteGame?
    @State private var reading: Letter?
    @State private var path: [String] = []
    @State private var points: [Meter: CGPoint] = [:]
    @State private var spark: Spark?
    @State private var bump: Meter?
    @State private var logged = 0
    @State private var filled = 0
    @State private var picked = 0

    @State private var offset: CGFloat = 0
    @State private var headerHeight: CGFloat = 60

    /// How far the den shrinks as the page scrolls under it (to 72% of its height).
    private static let squeeze: CGFloat = 0.28

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { screen in
                let denFull = screen.size.width * DenScene.plan.height / DenScene.plan.width
                let shrink = min(max(offset, 0), denFull * Self.squeeze)
                let pinnedHeight = 8 + headerHeight + 8 + denFull + 2 + 36 + 14
                ScrollViewReader { reader in
                    ZStack(alignment: .top) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                Color.clear.frame(height: pinnedHeight).id("tour-top")
                                    .background(GeometryReader { g in
                                        Color.clear.preference(key: ScrollOffset.self, value: -g.frame(in: .named("scroll")).minY)
                                    })
                                WeekStrip { picked += 1 }.tourStop(.week).padding(.top, 10).id("tour-week")
                                if let l = den.letter, !den.lettersRead.contains(l.week) {
                                    LetterPrompt(letter: l) { picked += 1; reading = l }.padding(.top, 20)
                                }
                                JournalCard { path.append("journal") }.tourStop(.vitals).padding(.top, 20).id("tour-vitals")
                                AskCard().padding(.top, 14)
                                habits.padding(.top, 36).id("habits")
                                TakeAMinute { picked += 1; game = $0 }.padding(.top, 40)
                                progress.padding(.top, 32)
                            }
                            .padding(.horizontal, 20).padding(.bottom, 48)
                        }
                        .coordinateSpace(.named("scroll"))
                        .onPreferenceChange(ScrollOffset.self) { offset = $0 }
                        .scrollDisabled(den.tour != nil)

                        // Him, always: the header, his den (squeezing a little as you scroll) and his line,
                        // pinned to the top with the page sliding underneath.
                        VStack(alignment: .leading, spacing: 0) {
                            header.padding(.top, 8)
                                .background(GeometryReader { g in Color.clear.preference(key: HeaderHeight.self, value: g.size.height) })
                            DenScene(bump: bump).tourStop(.den)
                                .frame(height: denFull - shrink)
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, -20).padding(.top, 8)
                            Text(den.line)
                                .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                                .contentTransition(.opacity).animation(.easeInOut(duration: 0.3), value: den.line)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: 36, maxHeight: 36, alignment: .topLeading)
                                .padding(.top, 2).padding(.bottom, 14)
                                .accessibilityLabel("Narmeset: \(den.line)")
                        }
                        .padding(.horizontal, 20)
                        .background(alignment: .bottom) {
                            Color.fgSurface.ignoresSafeArea(edges: .top)
                                .overlay(alignment: .bottom) {
                                    Rectangle().fill(Color.fgLine).frame(height: 1).opacity(offset > 4 ? 1 : 0)
                                        .animation(.easeOut(duration: 0.2), value: offset > 4)
                                }
                        }
                        .onPreferenceChange(HeaderHeight.self) { headerHeight = $0 }
                    }
                    .coordinateSpace(.named("den"))
                    .onPreferenceChange(DenPoints.self) { points = $0 }
                    .overlay(alignment: .topLeading) { if let s = spark { SparkView(spark: s).allowsHitTesting(false) } }
                    .overlayPreferenceValue(TourAnchors.self) { anchors in
                        GeometryReader { g in
                            if let stop = den.tour {
                                TourOverlay(anchors: anchors, proxy: g, stop: stop,
                                            next: { picked += 1; withAnimation(.snappy) { den.nextTourStop() } },
                                            skip: { withAnimation(.easeOut) { den.endTour() } })
                                    .transition(.opacity)
                            }
                        }
                    }
                    .onChange(of: den.tour) { _, stop in
                        guard let stop else { withAnimation(.snappy) { reader.scrollTo("tour-top", anchor: .top) }; return }
                        withAnimation(.snappy) { reader.scrollTo(stop.scrollID, anchor: stop == .rest ? .bottom : stop == .den || stop == .menu ? .top : .center) }
                    }
                    .onAppear {
                        #if DEBUG
                        if ProcessInfo.processInfo.arguments.contains("-demoScroll") { reader.scrollTo("habits", anchor: .top) }
                        if ProcessInfo.processInfo.arguments.contains("-demoLathe") { game = .lathe }
                        #endif
                        if !den.toured, den.tour == nil {
                            Task { try? await Task.sleep(for: .milliseconds(700)); withAnimation(.easeIn) { den.startTour() } }
                        } else {
                            Task { try? await Task.sleep(for: .milliseconds(600)); await den.openedDen() }
                        }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .background(Color.fgSurface.ignoresSafeArea())
            .overlay(alignment: .top) {
                if let m = den.milestone {
                    MilestoneBanner(habit: m.habit, days: m.days) { withAnimation { den.milestone = nil } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .top) {
                if den.milestone == nil, den.tour == nil, !den.newPieces.isEmpty {
                    PieceBanner(pieces: den.newPieces) { withAnimation { den.newPieces = [] } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.4), value: den.milestone?.days)
            .animation(.spring(duration: 0.4), value: den.newPieces)
            .navigationDestination(for: String.self) { id in
                if id == "sketchbook" { SketchbookView().tracksScreen("sketchbook") }
                else if id == "journal" { EarlierEntries().tracksScreen("journal") }
                else { HabitDetailView(habitID: id).tracksScreen("habit_detail") }
            }
            .toolbar(.hidden, for: .navigationBar)
            .fullScreenCover(item: $game) { g in GameScreen(game: g) { game = nil }.tracksScreen("game_\(g.rawValue)") }
            .sheet(item: $den.object) { m in ObjectSheet(meter: m).environmentObject(den) }
            .sheet(item: $reading) { l in LetterView(letter: l).environmentObject(den).tracksScreen("letter") }
            .sheet(isPresented: $editing) {
                HabitsView(onTour: {
                    editing = false
                    Task { try? await Task.sleep(for: .milliseconds(500)); withAnimation(.easeIn) { den.startTour() } }
                }).environmentObject(den).tracksScreen("settings")
            }
            .tracksScreen("den")
            .sensoryFeedback(.increase, trigger: logged)
            .sensoryFeedback(.success, trigger: filled)
            .sensoryFeedback(.selection, trigger: picked)
        }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.fgAppTitle).tracking(-0.85).foregroundStyle(Color.fgInk)
                if den.isToday {
                    Text(subtitle).font(.fg(14, .semibold, relativeTo: .subheadline)).foregroundStyle(Color.fgMuted)
                } else {
                    Button { withAnimation(.snappy) { den.selectedDay = den.today }; picked += 1 } label: {
                        Text("Back to today")
                    }
                    .buttonStyle(DraftedButtonStyle(kind: .link))
                }
            }
            Spacer()
            Button { editing = true } label: { Image(systemName: "line.3.horizontal") }
                .buttonStyle(SquareButtonStyle())
                .tourStop(.menu)
                .accessibilityLabel("Habits and settings")
        }
    }

    private var title: String {
        let d = den.selectedDay
        if d == den.today.adding(-1) { return "Yesterday" }
        return d.date().formatted(.dateTime.weekday(.wide))
    }

    private var subtitle: String {
        let date = den.today.date().formatted(.dateTime.month(.wide).day())
        let n = den.goodDays
        return n >= 2 ? "\(date), \(n) good days in a row" : date
    }

    // MARK: the long clock

    /// How much of his room is drawn, what's next, the sketchbook, and the title block once it's finished.
    @ViewBuilder private var progress: some View {
        let total = RoomPiece.allCases.count
        VStack(alignment: .leading, spacing: 12) {
            if let next = den.ledger.nextPiece {
                let left = den.ledger.goodDaysToNextPiece
                Text("\(den.built.count) of \(total) parts of his room drawn. \(next.name) is sketched in a bit more with each thing you log, and comes with this week's ask\(left.map { ", or after \($0) more good \($0 == 1 ? "day" : "days")" } ?? "").")
                    .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let first = den.ledger.goodDays.min().flatMap({ Day(key: $0) }) {
                TitleBlock(since: first, goodDays: den.goodDaysKept)
            }
            Button("Open the sketchbook") { path.append("sketchbook") }
                .buttonStyle(DraftedButtonStyle(kind: .link))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: habits

    private var habits: some View {
        VStack(alignment: .leading, spacing: 0) {
            let n = den.ledger.activeHabits.count
            RuledHeader(title: den.isToday ? "Today" : "\(title), \(den.selectedDay.date().formatted(.dateTime.month(.abbreviated).day()))",
                        note: n == 0 ? nil : (den.doneCount == n ? "All done" : "\(den.doneCount) of \(n) done"))
                .padding(.bottom, 4)

            if n == 0 {
                Button("Pick a few habits") { editing = true }
                    .buttonStyle(DraftedButtonStyle(kind: .outline)).padding(.top, 16)
            }

            ForEach(den.ledger.activeHabits) { h in
                let first = h.id == den.ledger.activeHabits.first?.id
                HabitRow(habit: h, completion: den.completion(h), progress: den.progressText(h),
                         streak: den.ledger.streak(h, today: den.today),
                         onLog: { from in log(h, from: from) },
                         onOpen: { path.append(h.id) },
                         onUndo: { den.untap(h); logged += 1 })
                    .tourStop(first ? .habits : nil)
                    .id(first ? "tour-habits" : h.id)
                Rectangle().fill(Color.fgLine).frame(height: 1)
            }

            if den.healthState == .notAsked, den.ledger.activeHabits.contains(where: \.fromHealth) {
                Button("Count steps, exercise and sleep from Apple Health") { Task { await den.connectHealth() } }
                    .buttonStyle(DraftedButtonStyle(kind: .outline)).padding(.top, 20)
            }

            Button(den.isRestDay ? "Undo the rest day" : (den.isToday ? "Take today off" : "Make it a rest day")) {
                withAnimation(.snappy) { den.setRestDay(!den.isRestDay) }; picked += 1
            }
            .buttonStyle(DraftedButtonStyle(kind: .link))
            .tourStop(.rest)
            .id("tour-rest")
            .padding(.top, 24)
            .accessibilityHint("A rest day doesn't count against him or any streak")
            if den.isRestDay {
                Text("A rest day. It won't count against him or any streak.")
                    .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted).padding(.top, 10)
            }
        }
    }

    private func log(_ h: Habit, from: CGPoint) {
        let good = den.goodDayNow
        let filledUp = den.tap(h)
        logged += 1
        if den.goodDayNow != good { filled += 1 }
        // every log: the thing in his room it feeds gives a little bounce
        guard filledUp else {
            guard !reduceMotion else { return }
            Task {
                try? await Task.sleep(for: .milliseconds(120))
                withAnimation(.spring(response: 0.25, dampingFraction: 0.45)) { bump = h.meter }
                try? await Task.sleep(for: .milliseconds(200))
                withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { bump = nil }
            }
            return
        }
        if den.goodDayNow == good { filled += 1 }
        guard !reduceMotion, let to = points[h.meter] else { return }
        let s = Spark(meter: h.meter, from: from, to: to)
        spark = s
        Task {
            try? await Task.sleep(for: .milliseconds(560))
            if spark?.id == s.id { spark = nil }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { bump = h.meter }
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { bump = nil }
        }
    }
}

struct ScrollOffset: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
struct HeaderHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

// MARK: the week

/// The last seven days, a dot each: filled sage when everything got done, part-filled for part.
/// Tap one to fill in a day you forgot.
struct WeekStrip: View {
    @EnvironmentObject var den: DenModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onPick: () -> Void
    /// Today just became a good day: a ring goes out from its dot (0 to 1, then it's gone).
    @State private var ripple: Double = 1

    var body: some View {
        HStack(spacing: 0) {
            ForEach(den.week, id: \.self) { d in
                let c = den.ledger.dayCompletion(on: d) ?? 0, on = d == den.selectedDay, rest = den.ledger.isRestDay(d)
                let good = den.ledger.goodDays.contains(d.key) || c >= 0.5, almost = !good && den.ledger.oneAway(on: d)
                Button { withAnimation(.snappy) { den.selectedDay = d }; onPick() } label: {
                    VStack(spacing: 10) {
                        Text(d.date().formatted(.dateTime.weekday(.narrow)))
                            .font(.fg(12, .bold, relativeTo: .caption))
                            .foregroundStyle(on ? Color.fgInk : Color.fgMuted)
                        ZStack {
                            if rest {
                                Image(systemName: "moon.zzz").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.fgMuted)
                            } else if good {
                                Circle().fill(Color.fgSage)                              // a good day
                                    .transition(.scale(scale: 0.3).combined(with: .opacity))
                            } else if almost {
                                Circle().strokeBorder(Color.fgSage, lineWidth: 2)       // one habit short
                                Circle().fill(Color.fgSage).frame(width: 5, height: 5)
                            } else {
                                Circle().strokeBorder(d == den.today ? Color.fgInk : Color.fgLineStrong, lineWidth: 1.5)
                            }
                        }
                        .frame(width: 14, height: 14)
                        .animation(.spring(response: 0.45, dampingFraction: 0.55), value: good)
                        .overlay {
                            if d == den.today, ripple < 1 {
                                Circle().stroke(Color.fgSage, lineWidth: 1.5)
                                    .scaleEffect(1 + ripple * 1.8).opacity(1 - ripple)
                            }
                        }
                        .padding(4)
                        .overlay { if on { Circle().stroke(Color.fgInk, lineWidth: 1.5) } }
                        .animation(.easeOut(duration: 0.4), value: c)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(d.date().formatted(.dateTime.weekday(.wide).month().day())), \(rest ? "rest day" : good ? "a good day" : almost ? "one habit short" : d == den.today ? "still open" : "not a good day")")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .onChange(of: den.goodDayNow) { _, _ in
            guard !reduceMotion else { return }
            ripple = 0
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(30))
                withAnimation(.easeOut(duration: 1.1)) { ripple = 1 }
            }
        }
    }
}

struct Pie: Shape {
    var fraction: Double
    var animatableData: Double { get { fraction } set { fraction = newValue } }
    func path(in r: CGRect) -> Path {
        guard fraction > 0 else { return Path() }
        if fraction >= 1 { return Path(ellipseIn: r) }
        return Path { p in
            let c = CGPoint(x: r.midX, y: r.midY)
            p.move(to: c)
            p.addArc(center: c, radius: r.width / 2, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false)
            p.closeSubpath()
        }
    }
}

// MARK: vitals

/// His four vitals as small stats: the name, the number, a sage bar.
struct VitalsGrid: View {
    var vitals: Vitals
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ForEach(vitals.meters, id: \.self) { m in
                let v = vitals[m] ?? 0
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.title).font(.fgCaption).foregroundStyle(Color.fgMuted)
                    Text("\(Int((v * 100).rounded()))").font(.fgStat).tracking(-0.6).monospacedDigit()
                        .foregroundStyle(Color.fgInk).contentTransition(.numericText())
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.fgSunk)
                            Rectangle().fill(Color.fgSage).frame(width: g.size.width * v)
                        }
                    }
                    .frame(height: 4).clipShape(RoundedRectangle(cornerRadius: 2))
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.6), value: v)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(m.title), \(Int((v * 100).rounded())) out of 100")
            }
        }
    }
}

// MARK: a habit row

/// One habit: its icon, name, how far along, its streak, and a square button to log it (or "Health" when
/// Apple Health counts it). The row opens its streak page.
struct HabitRow: View {
    var habit: Habit
    var completion: Double
    var progress: String
    var streak: Int
    var onLog: (CGPoint) -> Void
    var onOpen: () -> Void
    var onUndo: () -> Void
    @State private var frame: CGRect = .zero

    private var done: Bool { completion >= 1 }
    private var logs: Bool { habit.source == .tap }

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    Image(systemName: habit.symbol).font(.system(size: 17, weight: .medium))
                        .foregroundStyle(done ? Color.fgSageText : Color.fgMuted).frame(width: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(habit.name).font(.fgHeading3).foregroundStyle(Color.fgInk)
                        HStack(spacing: 10) {
                            Text(progress).contentTransition(.numericText())
                            if streak >= 2 { Text("\(streak) days").foregroundStyle(Color.fgSageText).contentTransition(.numericText()) }
                        }
                        .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                        if completion > 0, !done {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(Color.fgSunk)
                                    Rectangle().fill(Color.fgSage).frame(width: g.size.width * completion)
                                }
                            }
                            .frame(height: 3).clipShape(RoundedRectangle(cornerRadius: 1.5)).padding(.top, 6)
                            .animation(.spring(response: 0.5, dampingFraction: 0.8), value: completion)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(habit.name), \(progress)\(streak >= 2 ? ", \(streak) days in a row" : "")")
            .accessibilityHint("Opens its streak and calendar")

            if logs {
                Button { onLog(CGPoint(x: frame.midX, y: frame.midY)) } label: {
                    Image(systemName: habit.target <= 1 || done ? "checkmark" : "plus")
                }
                .buttonStyle(SquareButtonStyle(filled: done))
                .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("den")) }
                    .onChange(of: g.frame(in: .named("den"))) { _, f in frame = f } })
                .accessibilityLabel(habit.target <= 1 ? (done ? "Untick \(habit.name)" : "Tick off \(habit.name)")
                                    : done ? "Start \(habit.name) again from zero" : "Add one to \(habit.name)")
                .accessibilityActions {
                    if habit.target > 1, completion > 0 { Button("Take one back") { onUndo() } }
                }
            } else {
                Text("Health").font(.fg(12, .bold, relativeTo: .caption)).foregroundStyle(Color.fgMuted)
                    .frame(width: 52, alignment: .trailing)
                    .accessibilityLabel("Counted from Apple Health")
            }
        }
        .padding(.vertical, 14)
        .contextMenu {
            Button { onOpen() } label: { Label("Streak and calendar", systemImage: "calendar") }
            if logs, completion > 0 {
                Button { onUndo() } label: { Label(habit.target <= 1 ? "Not done after all" : "Take one back", systemImage: "arrow.uturn.backward") }
            }
        }
    }
}

// MARK: the dot that flies into his den

struct Spark: Equatable {
    let id = UUID()
    var meter: Meter
    var from: CGPoint
    var to: CGPoint
}

struct SparkView: View {
    let spark: Spark
    @State private var t: CGFloat = 0
    var body: some View {
        Circle().fill(Color.fgSage).frame(width: 12, height: 12)
            .modifier(Arc(from: spark.from, to: spark.to, t: t))
            .onAppear { withAnimation(.easeIn(duration: 0.55)) { t = 1 } }
    }
}

struct Arc: GeometryEffect {
    var from: CGPoint, to: CGPoint, t: CGFloat
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let c = CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - 90)
        let u = 1 - t
        let x = u * u * from.x + 2 * u * t * c.x + t * t * to.x
        let y = u * u * from.y + 2 * u * t * c.y + t * t * to.y
        return ProjectionTransform(CGAffineTransform(translationX: x - size.width / 2, y: y - size.height / 2))
    }
}

/// Behind the other screens: the plain Fox-blue page.
struct DenBackground: View {
    var body: some View { Color.fgSurface }
}
