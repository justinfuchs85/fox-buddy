import SwiftUI
import FoxBuddyKit

/// The den: the day and the week across the top, his room in the middle, and the day's habits as tiles that
/// fill up as you go. Logging one that fills sends a spark into the thing in his den it feeds.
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
                VStack(spacing: 0) {
                    VStack(spacing: 16) {
                        header
                        WeekStrip { picked += 1 }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
                    DenScene(bump: bump)
                    tray.id("tray")
                }
                .coordinateSpace(.named("den"))
                .onPreferenceChange(DenPoints.self) { points = $0 }
                .overlay(alignment: .topLeading) { if let s = spark { SparkView(spark: s).allowsHitTesting(false) } }
            }
            .onAppear {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-demoScroll") { reader.scrollTo("tray", anchor: .bottom) }
                #endif
            }
            }
            .scrollIndicators(.hidden)
            .background(alignment: .top) {
                // the wall above the fold when you pull down, the tray's colour below
                VStack(spacing: 0) { Color.denWall.frame(height: 600); Color.denTray }.ignoresSafeArea()
            }
            .overlay(alignment: .top) {
                if let m = den.milestone {
                    MilestoneBanner(habit: m.habit, days: m.days) { withAnimation { den.milestone = nil } }
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task { try? await Task.sleep(for: .seconds(8)); withAnimation { den.milestone = nil } }
                }
            }
            .animation(.spring(duration: 0.4), value: den.milestone?.days)
            .navigationDestination(for: String.self) { HabitDetailView(habitID: $0) }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $editing) { HabitsView().environmentObject(den) }
            .refreshable { await den.syncHealth() }
            .sensoryFeedback(.increase, trigger: logged)
            .sensoryFeedback(.success, trigger: filled)
            .sensoryFeedback(.selection, trigger: picked)
        }
    }

    // MARK: header

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 34, weight: .heavy)).foregroundStyle(Color.cream)
                    .contentTransition(.numericText())
                if den.isToday {
                    Text(subtitle).font(.subheadline.weight(.semibold)).foregroundStyle(Color.cream.opacity(0.6))
                } else {
                    Button { withAnimation(.snappy) { den.selectedDay = den.today }; picked += 1 } label: {
                        Text("Filling in \(den.selectedDay.date().formatted(.dateTime.month(.wide).day())). Back to today")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.foxOrange)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            Button { editing = true } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.cream).frame(width: 42, height: 42)
                    .background(Color.cream.opacity(0.08), in: Circle())
            }
            .accessibilityLabel("Habits and settings")
        }
    }

    private var title: String {
        let d = den.selectedDay
        if d == den.today { return d.date().formatted(.dateTime.weekday(.wide)) }
        if d == den.today.adding(-1) { return "Yesterday" }
        return d.date().formatted(.dateTime.weekday(.wide))
    }

    private var subtitle: String {
        let date = den.today.date().formatted(.dateTime.month(.wide).day())
        let n = den.goodDays
        return n >= 2 ? "\(date), \(n) good days in a row" : date
    }

    // MARK: the tray of habits

    private var tray: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text(den.isToday ? "Today" : title).font(.title2.weight(.heavy)).foregroundStyle(Color.cream)
                Spacer()
                let n = den.ledger.activeHabits.count
                if n > 0 {
                    Text(den.doneCount == n ? "All done" : "\(den.doneCount) of \(n) done")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Color.cream.opacity(0.55))
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 4)

            if den.ledger.activeHabits.isEmpty {
                Button { editing = true } label: {
                    Label("Pick a few habits for him", systemImage: "plus").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(Color.foxOrange).controlSize(.large)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(den.ledger.activeHabits) { h in
                    HabitTile(habit: h, completion: den.completion(h), progress: den.progressText(h),
                              streak: den.ledger.streak(h, today: den.today),
                              onLog: { from in log(h, from: from) },
                              onOpen: { path.append(h.id) },
                              onUndo: { den.untap(h); logged += 1 })
                }
            }

            if den.healthState == .notAsked, den.ledger.activeHabits.contains(where: \.fromHealth) {
                Button { Task { await den.connectHealth() } } label: {
                    Label("Count steps, exercise and sleep from Apple Health", systemImage: "heart.fill")
                        .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent).tint(Color.foxOrange).controlSize(.large)
            }

            Button {
                withAnimation(.snappy) { den.setRestDay(!den.isRestDay) }; picked += 1
            } label: {
                Label(den.isRestDay ? "\(den.isToday ? "Today" : "This day") is a rest day. Undo" : "Take \(den.isToday ? "today" : "this day") off",
                      systemImage: den.isRestDay ? "moon.zzz.fill" : "moon.zzz")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.cream.opacity(den.isRestDay ? 0.85 : 0.5))
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.plain)
            .accessibilityHint("A rest day doesn't count against him or your streaks")
        }
        .padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 40)
        .frame(maxWidth: .infinity)
        .background(Color.denTray, in: UnevenRoundedRectangle(topLeadingRadius: 30, topTrailingRadius: 30, style: .continuous))
        .padding(.top, -18)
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
            withAnimation(.spring(response: 0.3, dampingFraction: 0.45)) { bump = h.meter }
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { bump = nil }
        }
    }
}

// MARK: the week

/// The last seven days: a ring each for how much got done. Tap one to fill in a day you forgot.
struct WeekStrip: View {
    @EnvironmentObject var den: DenModel
    var onPick: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(den.week, id: \.self) { d in
                let c = den.ledger.dayCompletion(on: d) ?? 0, on = d == den.selectedDay, rest = den.ledger.isRestDay(d)
                Button {
                    withAnimation(.snappy) { den.selectedDay = d }; onPick()
                } label: {
                    VStack(spacing: 7) {
                        ZStack {
                            Circle().stroke(Color.cream.opacity(0.1), lineWidth: 4)
                            Circle().trim(from: 0, to: c).stroke(Color.foxOrange, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            if on { Circle().fill(Color.foxOrange).padding(5) }
                            Group {
                                if rest { Image(systemName: "moon.zzz.fill").font(.system(size: 11, weight: .bold)) }
                                else if c >= 1 && !on { Image(systemName: "checkmark").font(.system(size: 12, weight: .heavy)) }
                                else { Text(d.date().formatted(.dateTime.day())).font(.system(size: 13, weight: .heavy)) }
                            }
                            .foregroundStyle(on ? Color.ink : Color.cream.opacity(c >= 1 ? 0.9 : 0.55))
                        }
                        .frame(width: 38, height: 38)
                        .animation(.easeOut(duration: 0.5), value: c)
                        Text(d.date().formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(Color.cream.opacity(on ? 1 : 0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(d.date().formatted(.dateTime.weekday(.wide).month().day())), \(rest ? "rest day" : "\(Int((c * 100).rounded())) percent done")")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

// MARK: a habit tile

/// One habit. Its colour rises from the bottom as you go, and it's all colour once it's done.
struct HabitTile: View {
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
    private var tint: Color { .meter(habit.meter) }

    var body: some View {
        Button { logs ? onLog(CGPoint(x: frame.midX, y: frame.midY)) : onOpen() } label: {
            ZStack(alignment: .topLeading) {
                Liquid(level: done ? 1 : completion, wavy: !done && completion > 0)
                    .fill(tint.opacity(done ? 1 : 0.28))
                    .animation(.spring(response: 0.55, dampingFraction: 0.75), value: completion)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        Image(systemName: habit.symbol).font(.system(size: 20, weight: .bold))
                            .foregroundStyle(done ? Color.ink : tint)
                            .symbolEffect(.bounce, value: done)
                        Spacer()
                        if streak >= 2 {
                            Label("\(streak)", systemImage: "flame.fill").labelStyle(Tight())
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(done ? Color.ink.opacity(0.8) : Color.foxOrange)
                                .contentTransition(.numericText())
                        }
                    }
                    Spacer(minLength: 10)
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(habit.name).font(.system(size: 17, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
                            Text(progress).font(.caption.weight(.bold)).opacity(0.65).lineLimit(1).minimumScaleFactor(0.8)
                                .contentTransition(.numericText())
                        }
                        Spacer(minLength: 4)
                        badge
                    }
                }
                .foregroundStyle(done ? Color.ink : Color.cream)
                .padding(14)
            }
            .frame(height: 104)
            .background(Color.cream.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(Squish())
        .background(GeometryReader { g in Color.clear.onAppear { frame = g.frame(in: .named("den")) }
            .onChange(of: g.frame(in: .named("den"))) { _, f in frame = f } })
        .contextMenu {
            Button { onOpen() } label: { Label("Streak and calendar", systemImage: "calendar") }
            if logs, completion > 0 {
                Button { onUndo() } label: { Label(habit.target <= 1 ? "Not done after all" : "Take one back", systemImage: "arrow.uturn.backward") }
            }
        }
        .accessibilityLabel("\(habit.name), \(progress)\(streak >= 2 ? ", \(streak) days in a row" : "")")
        .accessibilityHint(logs ? (habit.target <= 1 ? (done ? "Double-tap to untick" : "Double-tap to tick off") : "Double-tap to add one") : "From Apple Health. Double-tap for its streak")
        .accessibilityAction(named: "Streak and calendar") { onOpen() }
    }

    @ViewBuilder private var badge: some View {
        if logs {
            Image(systemName: habit.target <= 1 ? (done ? "checkmark" : "checkmark") : (done ? "checkmark" : "plus"))
                .font(.system(size: 13, weight: .heavy))
                .frame(width: 30, height: 30)
                .background(done ? Color.ink.opacity(0.12) : Color.cream.opacity(0.1), in: Circle())
                .overlay(Circle().stroke(done ? .clear : Color.cream.opacity(0.35), lineWidth: 1.5))
                .opacity(habit.target <= 1 && !done ? 0.8 : 1)
        } else {
            Image(systemName: "heart.fill").font(.system(size: 11, weight: .bold)).opacity(0.4)
        }
    }
}

/// The fill: a level from the bottom, with a soft wave on top while it's partway.
struct Liquid: Shape {
    var level: Double
    var wavy: Bool
    var animatableData: Double { get { level } set { level = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        let y = r.maxY - r.height * min(max(level, 0), 1)
        guard level > 0 else { return p }
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: y))
        if wavy {
            let a: CGFloat = 4
            p.addCurve(to: CGPoint(x: r.midX, y: y), control1: CGPoint(x: r.width * 0.2, y: y - a), control2: CGPoint(x: r.width * 0.3, y: y + a))
            p.addCurve(to: CGPoint(x: r.maxX, y: y), control1: CGPoint(x: r.width * 0.7, y: y - a), control2: CGPoint(x: r.width * 0.8, y: y + a))
        } else {
            p.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

struct Squish: ButtonStyle {
    func makeBody(configuration c: Configuration) -> some View {
        c.label.scaleEffect(c.isPressed ? 0.95 : 1).animation(.spring(response: 0.25, dampingFraction: 0.6), value: c.isPressed)
    }
}

struct Tight: LabelStyle {
    func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 3) { c.icon; c.title } }
}

// MARK: the spark

struct Spark: Equatable {
    let id = UUID()
    var meter: Meter
    var from: CGPoint
    var to: CGPoint
}

/// A little glowing dot that arcs from the tile up into his den.
struct SparkView: View {
    let spark: Spark
    @State private var t: CGFloat = 0
    var body: some View {
        Circle()
            .fill(Color.meter(spark.meter))
            .frame(width: 18, height: 18)
            .shadow(color: Color.meter(spark.meter), radius: 10)
            .scaleEffect(1 - 0.4 * t)
            .modifier(Arc(from: spark.from, to: spark.to, t: t))
            .onAppear { withAnimation(.easeIn(duration: 0.55)) { t = 1 } }
    }
}

struct Arc: GeometryEffect {
    var from: CGPoint, to: CGPoint, t: CGFloat
    var animatableData: CGFloat { get { t } set { t = newValue } }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let lift = min(from.y, to.y) - 90
        let c = CGPoint(x: (from.x + to.x) / 2, y: lift)
        let u = 1 - t
        let x = u * u * from.x + 2 * u * t * c.x + t * t * to.x
        let y = u * u * from.y + 2 * u * t * c.y + t * t * to.y
        return ProjectionTransform(CGAffineTransform(translationX: x - size.width / 2, y: y - size.height / 2))
    }
}

// MARK: colours

/// Behind other screens (a habit's page, onboarding): the den's wall at dusk with a warm glow.
struct DenBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color.denWall, Color.denTray], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color.foxOrange.opacity(0.18), .clear], center: UnitPoint(x: 0.5, y: 0.15),
                           startRadius: 10, endRadius: 280)
        }
    }
}

extension Color {
    static let foxOrange = Color(red: 1.0, green: 0.48, blue: 0.27)
    static let cream = Color(red: 1.0, green: 0.945, blue: 0.863)     // #FFF1DC, his outline
    static let ink = Color(red: 0.14, green: 0.08, blue: 0.06)        // text on a full tile
    static let denWall = Color(red: 0.106, green: 0.145, blue: 0.188) // #1B2530
    static let denWallLow = Color(red: 0.141, green: 0.188, blue: 0.231)
    static let denFloor = Color(red: 0.231, green: 0.169, blue: 0.145) // #3B2B25
    static let denFloorDeep = Color(red: 0.173, green: 0.129, blue: 0.114)
    static let denTray = Color(red: 0.102, green: 0.078, blue: 0.067)  // #1A1411
    static func meter(_ m: Meter) -> Color {
        switch m {
        case .energy: return Color(red: 1.0, green: 0.74, blue: 0.30)
        case .rest: return Color(red: 0.55, green: 0.66, blue: 1.0)
        case .focus: return Color(red: 0.46, green: 0.86, blue: 0.70)
        case .spirit: return Color(red: 1.0, green: 0.55, blue: 0.66)
        }
    }
}
