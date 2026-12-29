import SwiftUI
import FoxBuddyKit

/// The den: the day and the week, his room drawn in pencil with him in it, his four vitals, and the day's
/// habits as ruled rows. Logging one that fills sends a small dot up into the thing in his den it feeds.
struct DenView: View {
    @EnvironmentObject var den: DenModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing = false
    @State private var path: [String] = []
    @State private var points: [Meter: CGPoint] = [:]
    @State private var spark: Spark?
    @State private var bump: Meter?
    @State private var logged = 0
    @State private var filled = 0
    @State private var picked = 0

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header.padding(.top, 8).id("tour-top")
                        WeekStrip { picked += 1 }.tourStop(.week).padding(.top, 24)
                        DenScene(bump: bump).tourStop(.den).padding(.horizontal, -20).padding(.top, 12).id("tour-den")
                        FigureCaption(text: den.look.line).padding(.top, 2)
                        progress.padding(.top, 14)
                        VitalsGrid(vitals: den.vitals).tourStop(.vitals).padding(.top, 26).id("tour-vitals")
                        habits.padding(.top, 40).id("habits")
                    }
                    .padding(.horizontal, 20).padding(.bottom, 48)
                    .coordinateSpace(.named("den"))
                    .onPreferenceChange(DenPoints.self) { points = $0 }
                    .overlay(alignment: .topLeading) { if let s = spark { SparkView(spark: s).allowsHitTesting(false) } }
                }
                .scrollDisabled(den.tour != nil)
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
                    withAnimation(.snappy) { reader.scrollTo(stop.scrollID, anchor: stop == .rest ? .bottom : .center) }
                }
                .onAppear {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-demoScroll") { reader.scrollTo("habits", anchor: .top) }
                    #endif
                    if !den.toured, den.tour == nil {
                        Task { try? await Task.sleep(for: .milliseconds(700)); withAnimation(.easeIn) { den.startTour() } }
                    }
                }
            }
            .scrollIndicators(.hidden)
            .background(Color.fgSurface.ignoresSafeArea())
            .overlay(alignment: .top) {
                if let m = den.milestone {
                    MilestoneBanner(habit: m.habit, days: m.days) { withAnimation { den.milestone = nil } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task { try? await Task.sleep(for: .seconds(8)); withAnimation { den.milestone = nil } }
                }
            }
            .overlay(alignment: .top) {
                if den.milestone == nil, den.tour == nil, !den.newPieces.isEmpty {
                    PieceBanner(pieces: den.newPieces) { withAnimation { den.newPieces = [] } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task { try? await Task.sleep(for: .seconds(10)); withAnimation { den.newPieces = [] } }
                }
            }
            .animation(.spring(duration: 0.4), value: den.milestone?.days)
            .animation(.spring(duration: 0.4), value: den.newPieces)
            .navigationDestination(for: String.self) { id in
                if id == "sketchbook" { SketchbookView() } else { HabitDetailView(habitID: id) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $editing) {
                HabitsView(onTour: {
                    editing = false
                    Task { try? await Task.sleep(for: .milliseconds(500)); withAnimation(.easeIn) { den.startTour() } }
                }).environmentObject(den)
            }
            .refreshable { await den.syncHealth() }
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
        let kept = den.goodDaysKept, total = RoomPiece.allCases.count
        VStack(alignment: .leading, spacing: 12) {
            if let next = RoomPiece.next(after: kept) {
                let left = next.goodDays - kept
                Text("\(den.built.count) of \(total) parts of his room drawn. \(next.name) comes after \(left) more good \(left == 1 ? "day" : "days").")
                    .font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let first = den.ledger.goodDays.min().flatMap({ Day(key: $0) }) {
                TitleBlock(since: first, goodDays: kept)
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
        let filledUp = den.tap(h)
        logged += 1
        guard filledUp else { return }
        filled += 1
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

// MARK: the week

/// The last seven days, a dot each: filled sage when everything got done, part-filled for part.
/// Tap one to fill in a day you forgot.
struct WeekStrip: View {
    @EnvironmentObject var den: DenModel
    var onPick: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(den.week, id: \.self) { d in
                let c = den.ledger.dayCompletion(on: d) ?? 0, on = d == den.selectedDay, rest = den.ledger.isRestDay(d)
                Button { withAnimation(.snappy) { den.selectedDay = d }; onPick() } label: {
                    VStack(spacing: 10) {
                        Text(d.date().formatted(.dateTime.weekday(.narrow)))
                            .font(.fg(12, .bold, relativeTo: .caption))
                            .foregroundStyle(on ? Color.fgInk : Color.fgMuted)
                        ZStack {
                            if rest {
                                Image(systemName: "moon.zzz").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.fgMuted)
                            } else {
                                Circle().stroke(c > 0 ? Color.fgSage : Color.fgLineStrong, lineWidth: 1.5)
                                Pie(fraction: c).fill(Color.fgSage)
                            }
                        }
                        .frame(width: 14, height: 14)
                        .padding(4)
                        .overlay { if on { Circle().stroke(Color.fgInk, lineWidth: 1.5) } }
                        .animation(.easeOut(duration: 0.4), value: c)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(d.date().formatted(.dateTime.weekday(.wide).month().day())), \(rest ? "rest day" : "\(Int((c * 100).rounded())) percent done")")
                .accessibilityAddTraits(on ? .isSelected : [])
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
                .accessibilityLabel(habit.target <= 1 ? (done ? "Untick \(habit.name)" : "Tick off \(habit.name)") : "Add one to \(habit.name)")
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
