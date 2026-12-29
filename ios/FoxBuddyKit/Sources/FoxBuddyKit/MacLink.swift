import Foundation

/// Lets the desktop fox on your Mac mention the den. When it's turned on, the iPhone sends a small status
/// (today's habits done or not, whether it's a good day yet, today's find) to Fox Buddy's relay, a Supabase
/// edge function; the Mac reads it with the same pairing code. Apple Health numbers aren't sent: Health habits
/// only say done or not yet.
public enum MacLink {
    public static let relay = URL(string: "https://euraxlqknuisazehpsla.supabase.co/functions/v1/foxbuddy-den")!
    static var group: UserDefaults { UserDefaults(suiteName: FoxBuddy.appGroup) ?? .standard }
    static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    /// The pairing: an 8-letter pair name and a 16-letter secret.
    public struct Pairing: Equatable, Sendable {
        public let pair: String, secret: String
        /// What you type (or paste) on the Mac: 24 letters in groups of four.
        public var code: String {
            let all = Array(pair + secret)
            return stride(from: 0, to: all.count, by: 4).map { String(all[$0..<min($0 + 4, all.count)]) }.joined(separator: "-")
        }
        public init(pair: String, secret: String) { self.pair = pair; self.secret = secret }
        /// Reads a code back, ignoring dashes, spaces and case.
        public init?(code: String) {
            let s = code.uppercased().filter { MacLink.alphabet.contains($0) }
            guard s.count == 24 else { return nil }
            pair = String(s.prefix(8)); secret = String(s.suffix(16))
        }
        public static func random() -> Pairing {
            var g = SystemRandomNumberGenerator()
            let pick = { (n: Int) in String((0..<n).map { _ in MacLink.alphabet[Int(g.next() % 32)] }) }
            return Pairing(pair: pick(8), secret: pick(16))
        }
    }

    public static var pairing: Pairing? {
        get { group.string(forKey: "mac.code").flatMap { Pairing(code: $0) } }
        set { group.set(newValue?.code, forKey: "mac.code") }
    }

    /// What the Mac gets: small, and only today.
    public static func status(_ l: Ledger, now: Date = Date(), calendar: Calendar = .current) -> [String: Any] {
        let today = Day(now, calendar: calendar)
        let habits: [[String: Any]] = l.activeHabits.map { h in
            var o: [String: Any] = ["id": h.id, "name": h.name, "done": l.completion(h, on: today) >= 1]
            if h.source == .tap { o["amount"] = l.amount(h.id, on: today); o["target"] = h.target; o["unit"] = h.unit }
            return o
        }
        var s: [String: Any] = [
            "v": 1, "day": today.key, "at": ISO8601DateFormatter().string(from: now),
            "tz": calendar.timeZone.identifier, "rest": l.isRestDay(today),
            "good": (l.dayCompletion(on: today) ?? 0) >= 0.5, "oneAway": l.oneAway(on: today),
            "habits": habits, "find": Find.of(today).line, "findName": Find.of(today).name,
            "goodDays": l.goodDays.count,
        ]
        if let next = RoomPiece.next(after: l.goodDays.count) {
            s["next"] = next.name; s["nextIn"] = next.goodDays - l.goodDays.count
        }
        return s
    }

    /// Sends today's status (when paired). Quiet about failures: the Mac just hears later.
    public static func push(_ l: Ledger, now: Date = Date()) async {
        guard let p = pairing, let body = try? JSONSerialization.data(withJSONObject: status(l, now: now)) else { return }
        var r = URLRequest(url: relay, timeoutInterval: 10)
        r.httpMethod = "POST"; r.httpBody = body
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(p.pair, forHTTPHeaderField: "x-den-pair"); r.setValue(p.secret, forHTTPHeaderField: "x-den-secret")
        _ = try? await URLSession.shared.data(for: r)
    }

    /// Turns it off: forgets the pairing here and on the relay.
    public static func unpair() async {
        guard let p = pairing else { return }
        pairing = nil
        var r = URLRequest(url: relay, timeoutInterval: 10)
        r.httpMethod = "DELETE"
        r.setValue(p.pair, forHTTPHeaderField: "x-den-pair"); r.setValue(p.secret, forHTTPHeaderField: "x-den-secret")
        _ = try? await URLSession.shared.data(for: r)
    }
}
