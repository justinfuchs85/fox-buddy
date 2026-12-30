import SwiftUI
import FoxBuddyKit

/// A page a month: the den as it was at the end of it, what got drawn in, and what went into it.
struct SketchbookView: View {
    @EnvironmentObject var den: DenModel

    var body: some View {
        let pages = den.ledger.sketchbook(today: den.today)
        let oldestFirst = pages.reversed().map(\.month)
        let openDays = Set(UsageStore.shared().load().opens.map { Day($0.at).key })
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("A page a month: the den as it was, and what went into it. The room only ever fills in; a bad week can't take any of it back.")
                    .font(.fgBodySmall).lineSpacing(3).foregroundStyle(Color.fgMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 28)
                if !den.allLetters.isEmpty {
                    RuledHeader(title: "His letters", note: "\(den.allLetters.count)")
                    ForEach(den.allLetters) { l in
                        NavigationLink { LetterView(letter: l) } label: {
                            HStack {
                                Image(systemName: "envelope").foregroundStyle(Color.fgMuted)
                                Text("The week of \((Day(key: l.week) ?? den.today).date().formatted(.dateTime.month(.wide).day()))")
                                    .font(.fg(15, .semibold, relativeTo: .body)).foregroundStyle(Color.fgInk)
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.fgMuted)
                            }
                            .padding(.vertical, 12)
                            .overlay(alignment: .bottom) { Rectangle().fill(Color.fgLine).frame(height: 1) }
                        }
                        .buttonStyle(.plain)
                    }
                    Color.clear.frame(height: 36)
                }
                ForEach(Array(pages.enumerated()), id: \.element.id) { i, page in
                    let previous = i + 1 < pages.count ? pages[i + 1] : nil
                    SketchPageView(page: page, figure: (oldestFirst.firstIndex(of: page.month) ?? 0) + 1,
                                   current: page.month == den.today.monthKey,
                                   newPieces: Array(page.built.dropFirst(previous?.built.count ?? 0)),
                                   finds: openDays.filter { $0.hasPrefix(page.month) }.sorted().compactMap { Day(key: $0) }.map { Find.of($0).name })
                        .padding(.bottom, 40)
                }
            }
            .padding(20)
        }
        .background(Color.fgSurface.ignoresSafeArea())
        .navigationTitle("Sketchbook")
        .navigationBarTitleDisplayMode(.large)
    }
}

struct SketchPageView: View {
    var page: SketchPage
    var figure: Int
    var current: Bool
    var newPieces: [RoomPiece]
    /// What he found on the days you looked.
    var finds: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SketchRoom(page: page)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.fgSunk))
            FigureCaption(number: figure, text: "\(monthName)\(current ? ", so far" : "")")
            ShareLink(item: ShareCard(page: page, title: monthName, subtitle: "\(page.goodDays) good days in Narmeset's den").image(),
                      message: Text("\(monthName) in Narmeset's den: \(page.goodDays) good days."),
                      preview: SharePreview(monthName, image: ShareCard(page: page, title: monthName, subtitle: "").image())) {
                Text("Share this page")
            }
            .buttonStyle(DraftedButtonStyle(kind: .link))
            if !newPieces.isEmpty {
                Text("Drawn in: \(newPieces.map { $0.name.lowercased() }.joined(separator: ", ")).")
                    .font(.fgBodySmall).foregroundStyle(Color.fgSageText)
            }
            if !finds.isEmpty {
                Text("Found: \(Array(NSOrderedSet(array: finds)).compactMap { $0 as? String }.joined(separator: ", ")).")
                    .font(.fgBodySmall).foregroundStyle(Color.fgMuted).fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 16) {
                stat("\(page.goodDays)", page.goodDays == 1 ? "good day" : "good days")
                ForEach(page.totals.prefix(5), id: \.habitID) { t in
                    let (n, label) = Self.describe(t)
                    stat(n, label)
                }
            }
            .padding(.top, 4)
        }
    }

    private var monthName: String {
        guard let d = Day(key: page.month + "-01") else { return page.month }
        return d.date().formatted(.dateTime.month(.wide).year())
    }

    private func stat(_ n: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(n).font(.fgStat).tracking(-0.6).monospacedDigit().foregroundStyle(Color.fgInk)
            Text(label).font(.fgCaption).foregroundStyle(Color.fgMuted).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    /// A habit's month as one number worth reading: miles rather than steps, hours rather than minutes.
    static func describe(_ t: SketchPage.Total) -> (String, String) {
        switch t.source {
        case .steps:
            let miles = t.amount / 2000
            return (miles.formatted(.number.precision(.fractionLength(0))), "miles walked")
        case .exerciseMinutes:
            let h = t.amount / 60
            return (h.formatted(.number.precision(.fractionLength(h < 10 ? 1 : 0))), "hours of exercise")
        case .sleepHours:
            return ("\(t.fullDays)", t.fullDays == 1 ? "full night of sleep" : "full nights of sleep")
        case .tap:
            if t.unit.isEmpty || t.unit == "times" {
                return ("\(t.fullDays)", "days of \(t.name.lowercased())")
            }
            return (Int(t.amount).formatted(), "\(t.unit) of \(t.name.lowercased())")
        }
    }
}

/// Shown the morning a new part of his room appears.
struct PieceBanner: View {
    @EnvironmentObject var den: DenModel
    var pieces: [RoomPiece]
    var dismiss: () -> Void
    @State private var notify = DenNotifications.piece
    var body: some View {
        let p = pieces.last ?? .floorboards
        let page = den.pageNow
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                SquareTag(text: "New in his den", tone: .sage)
                Text(pieces.count > 1 ? "\(p.name), and \(pieces.count - 1) more" : p.name)
                    .font(.fgHeading2).tracking(-0.3).foregroundStyle(Color.fgInk)
                Text(p.line).font(.fgBodySmall).foregroundStyle(Color.fgMuted).fixedSize(horizontal: false, vertical: true)
                TellSomeone(prompt: p.tellSomeone,
                            card: ShareCard(page: page, title: p.name, subtitle: "Drawn into Narmeset's den after \(den.goodDaysKept) good days."),
                            message: "\(p.name) in Narmeset's den, after \(den.goodDaysKept) good days.")
                    .padding(.top, 4)
                if !notify {
                    Button("Tell me next time") { Task { let ok = await DenNotifications.ask(); DenNotifications.piece = ok; notify = ok; den.scheduleHeadsUp() } }
                        .buttonStyle(DraftedButtonStyle(kind: .link))
                }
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

/// The architect's title block, once the room is finished: whose den, and how long it took to draw.
struct TitleBlock: View {
    var since: Day
    var goodDays: Int
    var body: some View {
        HStack(spacing: 0) {
            Text("Narmeset's den").font(.fg(13, .heavy, relativeTo: .footnote)).foregroundStyle(Color.fgInk)
                .padding(.horizontal, 10).padding(.vertical, 8)
            Rectangle().fill(Color.fgLineStrong).frame(width: 1)
            Text("Drawn over \(goodDays) good days, since \(since.date().formatted(.dateTime.month(.wide).year()))")
                .font(.fg(12, .semibold, relativeTo: .caption)).foregroundStyle(Color.fgMuted)
                .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay(DraftedEdges().stroke(Color.fgLineStrong, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }
}
