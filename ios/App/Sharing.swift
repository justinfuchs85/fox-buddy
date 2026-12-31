import SwiftUI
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
            Text(ShareText.whoHeIs).font(.fg(13, .semibold)).foregroundStyle(Color.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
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
