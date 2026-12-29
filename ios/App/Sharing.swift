import SwiftUI
import UserNotifications
import FoxBuddyKit

// Bringing it home: like a kid with a certificate from school, each new thing in his den (and each streak
// milestone) comes with a nudge to show someone, and a picture of his den to send them.

extension RoomPiece {
    /// Who to show, in the spirit of "tell your mom".
    var tellSomeone: String {
        switch self {
        case .floorboards: return "Show someone who's seen your actual floor."
        case .frame: return "Send it to whoever put your first drawing on the fridge."
        case .rug: return "Tell your mom. She'll ask if it's machine washable."
        case .curtains: return "Send it to the friend who still uses a bedsheet for curtains."
        case .shelf: return "Tell the person who got you reading."
        case .lamp: return "Send it to whoever says you stay up too late."
        case .sillPlant: return "Show the friend who can keep plants alive."
        case .tree: return "Three months. Tell someone who'd be proud of you for it."
        case .picture: return "Send it to the artist in the family."
        case .scarf: return "Tell whoever knits. Or buys scarves. Either works."
        case .titleBlock: return "Six months. This one goes on the fridge: send it to someone with a fridge."
        }
    }
}

enum Milestones {
    static func tellSomeone(days: Int) -> String {
        switch days {
        case ..<30: return "A week in a row. Tell your mom."
        case ..<100: return "A month. Tell someone who's watched you start this before."
        case ..<365: return "A hundred days. That's worth a text to someone."
        default: return "A year. Call someone, actually."
        }
    }
}

/// The picture that gets sent: his den as it is now, what's new, and how long it took.
struct ShareCard: View {
    var page: SketchPage
    var title: String
    var subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SketchRoom(page: page)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.fgSunk))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.fg(26, .heavy)).tracking(-0.8).foregroundStyle(Color.fgInk)
                Text(subtitle).font(.fg(15, .semibold)).foregroundStyle(Color.fgMuted)
            }
            HStack {
                Rectangle().fill(Color.fgLine).frame(height: 1)
            }
            Text("Narmeset's den, Fox Buddy").font(.fg(12, .bold)).foregroundStyle(Color.fgMuted)
        }
        .padding(28)
        .frame(width: 430)
        .background(Color.fgSurface)
    }

    @MainActor
    func image() -> Image {
        let r = ImageRenderer(content: self)
        r.scale = 3
        if let ui = r.uiImage { return Image(uiImage: ui) }
        return Image(systemName: "photo")
    }
}

/// The nudge and the share button, for a banner.
struct TellSomeone: View {
    var prompt: String
    var card: ShareCard
    var message: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(prompt).font(.fg(14, .semibold, relativeTo: .subheadline)).foregroundStyle(Color.fgInk)
                .fixedSize(horizontal: false, vertical: true)
            let img = card.image()
            ShareLink(item: img, message: Text(message), preview: SharePreview(card.title, image: img)) {
                Text("Share his den")
            }
            .buttonStyle(DraftedButtonStyle(kind: .link))
        }
    }
}

// MARK: a heads-up the morning something new appears

enum PieceNotifications {
    static let id = "den.newPiece"
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "pieceNotifications") }
        set { UserDefaults.standard.set(newValue, forKey: "pieceNotifications") }
    }

    /// Asks iOS (once) and turns the heads-up on if allowed.
    static func turnOn() async -> Bool {
        let ok = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        on = ok
        return ok
    }

    /// If today, once it's over, would draw in a new piece, tell them at 8 tomorrow morning. Called whenever
    /// today changes; takes the heads-up back if today drops below a good day again.
    static func update(_ ledger: Ledger, today: Day) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        guard on, !ledger.isRestDay(today), (ledger.dayCompletion(on: today) ?? 0) >= 0.5,
              let next = RoomPiece.next(after: ledger.goodDays.count), next.goodDays == ledger.goodDays.count + 1 else { return }
        let c = UNMutableNotificationContent()
        c.title = "Something new in his den"
        c.body = "Yesterday counted. Come see what got drawn in."
        c.sound = .default
        var when = Calendar.current.dateComponents([.year, .month, .day], from: today.adding(1).date())
        when.hour = 8
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: when, repeats: false)))
    }
}
