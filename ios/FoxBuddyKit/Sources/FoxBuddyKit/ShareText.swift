import Foundation

/// What goes with a shared picture of his den. The picture does the explaining (it says who Narmeset is,
/// for someone who's never heard of him); the message only says what happened, in the sender's voice.
public enum ShareText {
    /// Who Narmeset is, in one sentence. It's on every shared picture.
    public static let whoHeIs = "Narmeset is the fox in Fox Buddy, my habit app. His den gets drawn in, piece by piece, as I keep my habits."

    /// A new piece in his den: "Narmeset's den just got its rug, after 21 good days."
    public static func piece(_ p: RoomPiece, goodDays: Int) -> String {
        "Narmeset's den just got its \(p.thing), after \(days(goodDays))."
    }

    /// A streak: "21 days of exercise in a row."
    public static func streak(days n: Int, habit: String) -> String {
        "\(n) days of \(habit.lowercased()) in a row."
    }

    /// A month's page from his sketchbook.
    public static func month(_ name: String, goodDays: Int, pieces: [RoomPiece]) -> String {
        let got = pieces.isEmpty ? "" : " Narmeset's den got \(list(pieces.map { "its \($0.thing)" })) out of it."
        return "\(name): \(days(goodDays)).\(got)"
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
