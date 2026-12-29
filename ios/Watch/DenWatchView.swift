import SwiftUI
import WatchKit
import FoxBuddyKit

// Foxglove on the wrist: Fox blue, cream ink, coral only for him, sage for done, square marks, Manrope.
extension Color {
    static let wSurface = Color(red: 10 / 255, green: 41 / 255, blue: 57 / 255)
    static let wRaised = Color(red: 17 / 255, green: 53 / 255, blue: 75 / 255)
    static let wInk = Color(red: 244 / 255, green: 237 / 255, blue: 226 / 255)
    static let wMuted = Color(red: 179 / 255, green: 194 / 255, blue: 200 / 255)
    static let wLine = Color(red: 106 / 255, green: 135 / 255, blue: 152 / 255)
    static let wCoral = Color(red: 1, green: 118 / 255, blue: 87 / 255)
    static let wSage = Color(red: 127 / 255, green: 163 / 255, blue: 145 / 255)
}
extension Font {
    static func w(_ size: CGFloat, _ weight: Font.Weight = .medium, relativeTo style: Font.TextStyle = .body) -> Font {
        let name = weight == .heavy ? "Manrope-ExtraBold" : weight == .bold ? "Manrope-Bold" : weight == .semibold ? "Manrope-SemiBold" : "Manrope-Medium"
        return .custom(name, size: size, relativeTo: style)
    }
}

/// Today, on your wrist: Narmeset, his line, and your habits to tick off.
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
    @State private var still: String?
    @Environment(\.scenePhase) private var phase
    private var today: Day { Day(Date()) }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let den {
                    VStack(alignment: .leading, spacing: 10) {
                        header(den)
                        ForEach(den.habits) { h in row(h, den) }
                        footer(den)
                    }
                    .padding(.horizontal, 2)
                } else {
                    VStack(spacing: 10) {
                        fox(names: ["awake"]).frame(height: 70)
                        Text("Open Fox Buddy on your iPhone once to bring him over.")
                            .font(.w(14)).foregroundStyle(Color.wMuted).multilineTextAlignment(.center)
                    }
                }
            }
            .navigationTitle("Narmeset")
            .containerBackground(Color.wSurface.gradient, for: .navigation)
        }
        .onReceive(NotificationCenter.default.publisher(for: .watchDenChanged)) { _ in den = WatchStore.load() }
        .onReceive(NotificationCenter.default.publisher(for: .denChangedElsewhere)) { _ in den = WatchStore.load() }
        .onChange(of: phase) { _, p in if p == .active { den = WatchStore.load() } }
    }

    private func header(_ den: WatchDen) -> some View {
        VStack(spacing: 6) {
            fox(names: [still, WatchStore.reaction(), den.mood, "awake"].compactMap { $0 })
                .frame(height: 76)
                .frame(maxWidth: .infinity)
            Text(den.day == today ? den.line : "A new day. He's waiting to hear from your iPhone.")
                .font(.w(13)).foregroundStyle(Color.wMuted)
                .lineLimit(3).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(den.doneCount(today: today))").font(.w(24, .heavy, relativeTo: .title2)).foregroundStyle(Color.wInk)
                Text("of \(den.habits.count) today").font(.w(13, .semibold)).foregroundStyle(Color.wMuted)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private func row(_ h: Habit, _ den: WatchDen) -> some View {
        let a = den.amount(h.id, today: today), done = den.completion(h, today: today) >= 1
        let label = HStack(spacing: 8) {
            Image(systemName: h.symbol).font(.system(size: 14)).foregroundStyle(done ? Color.wSage : Color.wInk)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(h.name).font(.w(15, .bold, relativeTo: .headline)).foregroundStyle(Color.wInk).lineLimit(1)
                Text(Self.progress(h, a)).font(.w(12, .semibold, relativeTo: .caption)).foregroundStyle(Color.wMuted).lineLimit(1)
            }
            Spacer(minLength: 4)
            if h.source == .tap {
                RoundedRectangle(cornerRadius: 2)
                    .fill(done ? Color.wSage : Color.clear)
                    .overlay { RoundedRectangle(cornerRadius: 2).stroke(done ? Color.wSage : Color.wLine, lineWidth: 1.5) }
                    .overlay { if done { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.wSurface) } }
                    .frame(width: 22, height: 22)
            } else {
                Image(systemName: "heart.text.square").font(.system(size: 13)).foregroundStyle(Color.wMuted)
                    .accessibilityLabel("from Apple Health")
            }
        }
        .padding(.vertical, 9).padding(.horizontal, 10)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color.wRaised))

        if h.source == .tap {
            Button { log(h) } label: { label }
                .buttonStyle(.plain)
                .accessibilityLabel("\(h.name), \(Self.progress(h, a))")
                .accessibilityHint(h.target <= 1 ? (done ? "Double tap to undo" : "Double tap to mark done") : "Double tap to add one")
        } else {
            label.accessibilityElement(children: .combine)
        }
    }

    private func footer(_ den: WatchDen) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if den.goodDayStreak > 1 {
                Text("\(den.goodDayStreak) good days in a row").font(.w(13, .bold)).foregroundStyle(Color.wSage)
            }
            Text("\(den.goodDaysKept) good \(den.goodDaysKept == 1 ? "day" : "days") in his room").font(.w(12, .semibold)).foregroundStyle(Color.wMuted)
        }
        .padding(.top, 4)
    }

    private func fox(names: [String]) -> some View {
        Group {
            if let d = WatchStore.stillData(names), let img = UIImage(data: d) {
                Image(uiImage: img).resizable().scaledToFit()
                    .id(names.first)
                    .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
            } else {
                Image(systemName: "pawprint.fill").font(.system(size: 34)).foregroundStyle(Color.wCoral)
            }
        }
        .accessibilityLabel("Narmeset")
    }

    private func log(_ h: Habit) {
        guard var d = den else { return }
        let before = d.completion(h, today: today)
        let tap = d.tap(h, today: today)
        let after = d.completion(h, today: today)
        den = d
        WatchStore.save(d)
        WatchLink.shared.send(tap)
        if before < 1, after >= 1 {
            WKInterfaceDevice.current().play(.success)
            let r = ["steps", "exercise", "sleep", "read", "water", "family"].contains(h.id) ? "react-\(h.id)" : "react-done"
            WatchStore.react(r)
            withAnimation(.spring(duration: 0.4)) { still = r }
            Task { try? await Task.sleep(for: .seconds(60)); withAnimation { if still == r { still = nil } } }
        } else {
            WKInterfaceDevice.current().play(.click)
        }
    }

    static func progress(_ h: Habit, _ a: Double) -> String {
        switch h.source {
        case .steps: return "\(Int(a).formatted()) of \(Int(h.target).formatted()) steps"
        case .exerciseMinutes: return "\(Int(a)) of \(Int(h.target)) min"
        case .sleepHours: return "\(a.formatted(.number.precision(.fractionLength(1)))) of \(h.target.formatted(.number.precision(.fractionLength(0...1)))) h"
        case .tap:
            if h.target <= 1 { return a >= 1 ? "Done" : "Not yet" }
            return "\(Int(a)) of \(Int(h.target))\(h.unit.isEmpty ? "" : " \(h.unit)")"
        }
    }
}
