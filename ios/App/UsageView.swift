import SwiftUI
import Charts
import FoxBuddyKit

/// When you actually open the app: kept on this iPhone only, for studying your own habit of coming back.
struct UsageView: View {
    @State private var log = UsageStore.shared().load()
    @State private var confirmClear = false
    private let today = Day(Date())

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                let days = log.openDays(30, today: today)
                let opened = days.filter { $0.1 > 0 }.count
                Text("Kept on this iPhone only. Nothing here is sent anywhere.")
                    .font(.fgBodySmall).foregroundStyle(Color.fgMuted)

                RuledHeader(title: "The last 30 days", note: "Opened on \(opened)").padding(.top, 28)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 10), spacing: 6) {
                    ForEach(days, id: \.0) { d, n in
                        Circle().fill(n > 0 ? Color.fgSage.opacity(min(1, 0.45 + 0.2 * Double(n))) : Color.fgSunk)
                            .overlay { if d == today { Circle().stroke(Color.fgInk, lineWidth: 1.2) } }
                            .aspectRatio(1, contentMode: .fit)
                            .accessibilityLabel("\(d.date().formatted(.dateTime.month().day())): \(n == 0 ? "not opened" : "\(n) opens")")
                    }
                }
                .padding(.top, 16)

                RuledHeader(title: "Time of day").padding(.top, 36)
                let hours = log.opensByHour()
                let peak = hours.max() ?? 0
                Chart(Array(hours.enumerated()), id: \.offset) { h, n in
                    BarMark(x: .value("Hour", h), y: .value("Opens", n), width: .ratio(0.7))
                        .foregroundStyle(n == peak && n > 0 ? Color.fgInk : Color.fgSage)
                        .clipShape(RoundedRectangle(cornerRadius: 1))
                }
                .chartXScale(domain: -0.5...23.5)
                .chartXAxis {
                    AxisMarks(values: [0, 6, 12, 18]) { v in
                        AxisValueLabel { Text(Self.hourName(v.as(Int.self) ?? 0)).font(.fgCaption).foregroundStyle(Color.fgMuted) }
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 140).padding(.top, 16)
                if peak > 0, let h = hours.firstIndex(of: peak) {
                    Text("Most often around \(Self.hourName(h)).").font(.fgBodySmall).foregroundStyle(Color.fgMuted).padding(.top, 8)
                }

                RuledHeader(title: "How you got here").padding(.top, 36)
                let sources = log.opensBySource().sorted { $0.value > $1.value }
                if sources.isEmpty {
                    Text("Nothing yet. Open the app a few times and come back.").font(.fgBodySmall).foregroundStyle(Color.fgMuted).padding(.top, 12)
                }
                ForEach(sources, id: \.key) { k, n in
                    HStack {
                        Text(Self.sourceName(k)).font(.fgHeading3).foregroundStyle(Color.fgInk)
                        Spacer()
                        Text("\(n)").font(.fgHeading3).monospacedDigit().foregroundStyle(Color.fgInk)
                    }
                    .padding(.vertical, 12)
                    Rectangle().fill(Color.fgLine).frame(height: 1)
                }

                RuledHeader(title: "Logging").padding(.top, 36)
                HStack(alignment: .top, spacing: 0) {
                    stat("\(log.events.filter { $0.kind == .log }.count)", "in the app")
                    stat("\(log.events.filter { $0.kind == .widgetLog }.count)", "from the widget")
                    stat("\(log.events.filter { $0.kind == .watchLog }.count)", "on the Watch")
                }
                .padding(.top, 16)
                HStack(alignment: .top, spacing: 0) {
                    stat(log.medianSession.map { Self.duration($0) } ?? "–", "a typical visit")
                    stat("\(log.events.filter { $0.kind == .game }.count)", "games played")
                }
                .padding(.top, 16)

                VStack(alignment: .leading, spacing: 18) {
                    ShareLink(item: csvFile(), preview: SharePreview("Fox Buddy usage")) { Text("Export as a spreadsheet") }
                        .buttonStyle(DraftedButtonStyle(kind: .outline))
                    Button("Clear the record") { confirmClear = true }
                        .buttonStyle(DraftedButtonStyle(kind: .link))
                }
                .padding(.top, 36)
            }
            .padding(20)
        }
        .background(Color.fgSurface.ignoresSafeArea())
        .navigationTitle("When you open it")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Clear the record of when you've opened the app? Your habits and his den stay as they are.",
                            isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear the record", role: .destructive) { UsageStore.shared().clear(); log = UsageLog() }
        }
        .onAppear { log = UsageStore.shared().load() }
    }

    private func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n).font(.fgStat).tracking(-0.6).monospacedDigit().foregroundStyle(Color.fgInk)
            Text(label).font(.fgCaption).foregroundStyle(Color.fgMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func csvFile() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fox-buddy-usage.csv")
        try? log.csv().write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func hourName(_ h: Int) -> String {
        switch h { case 0: return "midnight"; case 12: return "noon"; case 1..<12: return "\(h) am"; default: return "\(h - 12) pm" }
    }
    static func sourceName(_ s: String) -> String {
        switch s {
        case "icon": return "The app icon"
        case "widget": return "The widget"
        case "notification:evening": return "The evening nudge"
        case "notification:piece": return "The morning heads-up"
        default: return s
        }
    }
    static func duration(_ s: Double) -> String { s < 60 ? "\(Int(s)) sec" : "\(Int((s / 60).rounded())) min" }
}
