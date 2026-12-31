import SwiftUI
import WatchKit
import FoxBuddyKit

// Foxglove on the wrist: the den colour picked on the phone, cream ink, coral only for him, sage for done, square marks, Manrope.
extension Color {
    /// The den colour picked on the phone (it comes with each den the phone sends).
    static var wTint: DenTint = .navy
    private static func hex(_ h: UInt32) -> Color {
        Color(red: Double((h >> 16) & 0xFF) / 255, green: Double((h >> 8) & 0xFF) / 255, blue: Double(h & 0xFF) / 255)
    }
    static var wSurface: Color { hex(wTint.palette.surface) }
    static var wSunk: Color { hex(wTint.palette.sunk) }
    static var wRaised: Color { hex(wTint.palette.raised) }
    static let wInk = Color(red: 244 / 255, green: 237 / 255, blue: 226 / 255)
    static var wMuted: Color { hex(wTint.palette.muted) }
    static var wLine: Color { hex(wTint.palette.lineStrong) }
    static var wHair: Color { hex(wTint.palette.line) }
    static let wCoral = Color(red: 1, green: 118 / 255, blue: 87 / 255)
    static let wSage = Color(red: 127 / 255, green: 163 / 255, blue: 145 / 255)
    static let wSageText = Color(red: 167 / 255, green: 201 / 255, blue: 182 / 255)
}
extension Font {
    static func w(_ size: CGFloat, _ weight: Font.Weight = .medium, relativeTo style: Font.TextStyle = .body) -> Font {
        let name = weight == .heavy ? "Manrope-ExtraBold" : weight == .bold ? "Manrope-Bold" : weight == .semibold ? "Manrope-SemiBold" : "Manrope-Medium"
        return .custom(name, size: size, relativeTo: style)
    }
}

/// Today, on your wrist, as pages you turn with the Digital Crown: first him, filling the screen, with the dots
/// and how many more make a good day; then one page per habit with a big button; then the week.
struct DenWatchView: View {
    @State private var den: WatchDen? = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoDen") {     // made-up data for simulator screenshots
            var l = Ledger(started: Day(Date()).adding(-30))
            for b in 1...30 { for h in l.habits { l.set(h.id, on: Day(Date()).adding(-b), to: h.target) } }
            l.recordProgress(today: Day(Date()))
            l.set("steps", on: Day(Date()), to: 6120); l.set("sleep", on: Day(Date()), to: 7.4); l.set("water", on: Day(Date()), to: 4)
            return WatchDen.from(l)
        }
        #endif
        return WatchStore.load()
    }()
    /// His reaction to something just logged here, and what he said about it, for a minute.
    @State private var still: String?
    @State private var said: String?
    @State private var page: Int = {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-demoPage"), i + 1 < a.count, let n = Int(a[i + 1]) { return n }   // for screenshots
        #endif
        return 0
    }()
    @Environment(\.scenePhase) private var phase
    private var today: Day { Day(Date()) }

    var body: some View {
        let _ = (Color.wTint = den?.tint.flatMap(DenTint.init(rawValue:)) ?? .navy)
        Group {
            if let den {
                TabView(selection: $page) {
                    hero(den).tag(0)
                    ForEach(Array(den.habits.enumerated()), id: \.element.id) { i, h in habitPage(h, den).tag(i + 1) }
                    weekPage(den).tag(den.habits.count + 1)
                }
                .tabViewStyle(.verticalPage)
                .containerBackground(Color.wSurface.gradient, for: .tabView)
            } else {
                VStack(spacing: 8) {
                    foxImage(["awake"]).frame(maxHeight: .infinity)
                    Text("Open Fox Buddy on your iPhone once to bring him over.")
                        .font(.w(13)).foregroundStyle(Color.wMuted).multilineTextAlignment(.center)
                }
                .containerBackground(Color.wSurface.gradient, for: .navigation)
            }
        }
        // a fresh copy from the iPhone; if there's none to read, keep what's showing rather than going blank
        .onReceive(NotificationCenter.default.publisher(for: .watchDenChanged)) { _ in den = WatchStore.load() ?? den }
        .onReceive(NotificationCenter.default.publisher(for: .denChangedElsewhere)) { _ in den = WatchStore.load() ?? den }
        .onChange(of: phase) { _, p in if p == .active { den = WatchStore.load() ?? den } }
    }

    // MARK: him

    /// The first page: him, as big as the screen allows, standing on a pencil horizon, with the dots in the corner
    /// and how many more make a good day under him.
    private func hero(_ den: WatchDen) -> some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Sketch().stroke(Color.wInk.opacity(0.22), lineWidth: 0.8)
                    .frame(width: g.size.width, height: g.size.height)
                foxImage(stills(den))
                    .frame(width: g.size.width * 1.02, height: g.size.height * 0.84)
                    .position(x: g.size.width / 2, y: g.size.height * 0.47)
                dots(den).padding(.leading, 4).padding(.top, 2)
                Text(status(den))
                    .font(.w(13, .bold, relativeTo: .footnote)).foregroundStyle(goodNow(den) ? Color.wSageText : Color.wMuted)
                    .frame(width: g.size.width).position(x: g.size.width / 2, y: g.size.height - 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Narmeset. \(den.doneCount(today: today)) of \(den.habits.count) done. \(status(den)). Turn the Digital Crown for your habits.")
    }

    private func stills(_ den: WatchDen) -> [String] {
        [still, WatchStore.reaction(), den.mood == "night" ? "w-sleep" : nil, den.mood, "awake"].compactMap { $0 }
    }

    // MARK: one habit

    /// A habit's page: what it is, how far along today, and a big square button (or, for Apple Health habits,
    /// where it stands). He watches from the corner and reacts when you log.
    private func habitPage(_ h: Habit, _ den: WatchDen) -> some View {
        let a = den.amount(h.id, today: today), done = den.completion(h, today: today) >= 1
        let streak = den.streaks[h.id] ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top) {
                Image(systemName: h.symbol).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(done ? Color.wSage : Color.wInk)
                    .padding(.top, 4)
                Spacer()
                foxImage(stills(den)).frame(width: 46, height: 46).accessibilityHidden(true)
            }
            Text(h.name).font(.w(21, .heavy, relativeTo: .title3)).foregroundStyle(Color.wInk).lineLimit(1).minimumScaleFactor(0.7)
            Text(Self.progress(h, a)).font(.w(14, .semibold)).foregroundStyle(Color.wMuted).lineLimit(1)
            if let said { Text(said).font(.w(12, .semibold)).foregroundStyle(Color.wSageText).lineLimit(2).transition(.opacity) }
            Spacer(minLength: 4)
            if h.source == .tap {
                Button { log(h) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: done ? "checkmark" : "plus").font(.system(size: 17, weight: .heavy))
                        Text(done ? "Done" : h.target > 1 ? "Log one" : "Done it")
                            .font(.w(14, .heavy)).tracking(1.2).textCase(.uppercase)
                    }
                    .foregroundStyle(done ? Color.wSurface : Color.wInk)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: 4).fill(done ? Color.wSage : Color.wRaised))
                    .overlay { if !done { RoundedRectangle(cornerRadius: 4).stroke(Color.wLine, lineWidth: 1.5) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(h.name), \(Self.progress(h, a))")
                .accessibilityHint(h.target <= 1 ? (done ? "Double tap to take it back" : "Double tap to mark done") : (done ? "Double tap to start again" : "Double tap to add one"))
            } else {
                HStack(spacing: 8) {
                    Image(systemName: done ? "checkmark" : "heart.text.square").font(.system(size: 15, weight: .bold))
                    Text(done ? "Done, from Apple Health" : "Counted by Apple Health").font(.w(13, .bold))
                }
                .foregroundStyle(done ? Color.wSageText : Color.wMuted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 4).stroke(Color.wHair, lineWidth: 1))
            }
            Text(streak > 1 ? "\(streak) days in a row" : " ").font(.w(11, .semibold)).foregroundStyle(Color.wMuted)
                .frame(maxWidth: .infinity, alignment: .center)
        }
        .padding(.horizontal, 4)
    }

    // MARK: the week

    private func weekPage(_ den: WatchDen) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This week").font(.w(18, .heavy, relativeTo: .headline)).foregroundStyle(Color.wInk)
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    let d = today.adding(i - 6), mark = den.week?[i] ?? (d == today ? "open" : "none")
                    VStack(spacing: 5) {
                        Text(d.date().formatted(.dateTime.weekday(.narrow))).font(.w(11, .heavy))
                            .foregroundStyle(d == today ? Color.wInk : Color.wMuted)
                        Group {
                            switch mark {
                            case "good": Circle().fill(Color.wSage)
                            case "almost": Circle().strokeBorder(Color.wSage, lineWidth: 1.6)
                            case "rest": Circle().strokeBorder(Color.wHair, lineWidth: 1.6)
                            case "open": Circle().strokeBorder(Color.wInk, lineWidth: 1.6)
                            default: Circle().strokeBorder(Color.wLine, lineWidth: 1.6)
                            }
                        }
                        .frame(width: 13, height: 13)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("This week: \((den.week ?? []).filter { $0 == "good" }.count) good days")
            Rectangle().fill(Color.wInk).frame(height: 1.5)
            if den.goodDayStreak > 1 {
                Text("\(den.goodDayStreak) good days in a row").font(.w(14, .bold)).foregroundStyle(Color.wSageText)
            }
            Text("\(den.goodDaysKept) good \(den.goodDaysKept == 1 ? "day" : "days") in his room").font(.w(13, .semibold)).foregroundStyle(Color.wMuted)
            Text(den.day == today ? den.line : "A new day. He's waiting to hear from your iPhone.")
                .font(.w(13, .semibold)).foregroundStyle(Color.wInk).lineLimit(3)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
    }

    // MARK: pieces

    private func dots(_ den: WatchDen) -> some View {
        let n = min(den.habits.count, 8), done = den.doneCount(today: today)
        return HStack(spacing: 4) {
            ForEach(0..<n, id: \.self) { i in
                if i < done { Circle().fill(Color.wSage).frame(width: 7, height: 7) }
                else { Circle().strokeBorder(Color.wLine, lineWidth: 1.3).frame(width: 7, height: 7) }
            }
        }
    }
    private func goodNow(_ den: WatchDen) -> Bool { den.day == today && den.goodDayNeed(today: today) == 0 }
    private func status(_ den: WatchDen) -> String {
        guard den.day == today else { return "Waiting for your iPhone" }
        let need = den.goodDayNeed(today: today)
        return need == 0 ? "A good day" : "\(need) more for a good day"
    }

    private func foxImage(_ names: [String]) -> some View {
        Group {
            if let d = WatchStore.stillData(names), let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFit()
                    .id(names.first)
                    .transition(.scale(scale: 0.88, anchor: .bottom).combined(with: .opacity))
            } else {
                Image("fox-fallback").resizable().scaledToFit()          // until the iPhone sends his stills
            }
        }
        .accessibilityLabel("Narmeset")
    }

    private func log(_ h: Habit) {
        guard var d = den else { return }
        let before = d.completion(h, today: today), wasGood = d.goodDayNeed(today: today) == 0
        let tap = d.tap(h, today: today)
        let after = d.completion(h, today: today), nowGood = d.goodDayNeed(today: today) == 0
        den = d
        WatchStore.save(d)
        WatchLink.shared.send(tap)
        guard after > before else { WKInterfaceDevice.current().play(.click); return }
        let r: String, line: String
        if !wasGood, nowGood { r = "w-content"; line = "A good day. He's settling in." }
        else {
            r = h.id == "read" ? "w-read" : h.id == "family" ? "w-happy" : "w-glance-\(h.meter.rawValue)"
            line = after >= 1 ? "Done. He noticed." : "One more. He noticed."
        }
        WKInterfaceDevice.current().play(!wasGood && nowGood ? .success : before < 1 && after >= 1 ? .success : .click)
        WatchStore.react(r)
        withAnimation(.spring(duration: 0.4)) { still = r; said = line }
        Task {
            try? await Task.sleep(for: .seconds(60))
            withAnimation { if still == r { still = nil; said = nil } }
        }
    }

    static func progress(_ h: Habit, _ a: Double) -> String {
        switch h.source {
        case .steps: return "\(Int(a).formatted()) of \(Int(h.target).formatted()) steps"
        case .exerciseMinutes: return "\(Int(a)) of \(Int(h.target)) min"
        case .sleepHours: return "\(a.formatted(.number.precision(.fractionLength(1)))) of \(h.target.formatted(.number.precision(.fractionLength(0...1)))) h"
        case .tap:
            if h.target <= 1 { return a >= 1 ? "Done today" : "Not yet today" }
            return "\(Int(a)) of \(Int(h.target))\(h.unit.isEmpty ? "" : " \(h.unit)")"
        }
    }
}

/// A pencil horizon behind him, and faint rays to a point behind his head: the den, drawn small.
struct Sketch: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let h = r.height * 0.8, vp = CGPoint(x: r.midX, y: r.height * 0.62)
        p.move(to: CGPoint(x: r.minX - 4, y: h + 0.6)); p.addLine(to: CGPoint(x: r.maxX + 4, y: h - 0.4))
        for x in [r.minX - 30, r.width * 0.2, r.width * 0.8, r.maxX + 30] {
            let end = CGPoint(x: x, y: r.maxY + 10)
            let dx = end.x - vp.x, dy = end.y - vp.y
            p.move(to: CGPoint(x: vp.x + dx * 0.45, y: vp.y + dy * 0.45))      // starting partway, so they never cross behind him
            p.addLine(to: end)
        }
        return p
    }
}
