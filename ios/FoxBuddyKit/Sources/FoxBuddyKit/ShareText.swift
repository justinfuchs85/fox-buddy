import Foundation

/// What goes with a shared picture of his den. The person getting it has probably never heard of Narmeset,
/// so every message says who he is and why they're looking at his room, in the sender's own voice.
public enum ShareText {
    /// Who Narmeset is, in one sentence. On the picture itself too, in case the message gets dropped.
    public static let whoHeIs = "Narmeset is the fox in Fox Buddy, my habit app. His den gets drawn in, piece by piece, as I keep my habits."

    /// A new piece in his den: "His den just got its rug, after 21 good days."
    public static func piece(_ p: RoomPiece, goodDays: Int) -> String {
        "I've been keeping track of my habits in an app called Fox Buddy. A fox named Narmeset lives in it, and his den gets drawn in as I keep them up. After \(days(goodDays)), his den just got its \(p.thing)."
    }

    /// A streak: "21 days of reading in a row."
    public static func streak(days n: Int, habit: String) -> String {
        "\(n) days of \(habit.lowercased()) in a row. I track my habits in an app called Fox Buddy, where a fox named Narmeset has a den that fills in as I keep them up. This is his room right now."
    }

    /// A month's page from his sketchbook.
    public static func month(_ name: String, goodDays: Int, pieces: [RoomPiece]) -> String {
        let got = pieces.isEmpty ? "" : " His den got \(list(pieces.map { "its \($0.thing)" })) out of it."
        return "\(name) in my habit app, Fox Buddy: \(days(goodDays)).\(got) Narmeset is the fox who lives there; his den gets drawn in as I keep my habits."
    }

    static func days(_ n: Int) -> String { n == 1 ? "1 good day" : "\(n) good days" }

    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) and \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + ", and " + items.last!
        }
    }
}
