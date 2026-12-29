import Foundation
import CryptoKit
import Security

/// Lets the desktop fox on your Mac mention the den. When it's turned on, the iPhone sends a small status
/// (today's habits done or not, whether it's a good day yet, today's find) to Fox Buddy's relay, a Supabase
/// edge function; the Mac reads it with the same pairing code. Apple Health numbers aren't sent: Health habits
/// only say done or not yet.
///
/// End to end: the status is sealed on the iPhone (AES-GCM) with a key made from the pairing code, and only
/// the Mac, which has the same code, can open it. The relay sees a separate token, also made from the code,
/// that proves the request is yours but can't be turned back into the key. The code itself never leaves the
/// two devices; on the iPhone it's kept in the Keychain.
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
        get {
            if let old = group.string(forKey: "mac.code") {            // kept in settings before 0.2: move it over
                Keychain.set(old); group.removeObject(forKey: "mac.code")
            }
            return Keychain.get().flatMap { Pairing(code: $0) }
        }
        set { if let c = newValue?.code { Keychain.set(c) } else { Keychain.delete() }; group.removeObject(forKey: "mac.code") }
    }

    // MARK: keys from the code

    /// What the relay is shown instead of the secret: 64 hex characters, made from the code one way only.
    public static func authToken(_ p: Pairing) -> String {
        derive(p, info: "foxbuddy-den auth v1").withUnsafeBytes { Data($0) }.map { String(format: "%02x", $0) }.joined()
    }
    /// The key that seals the status; never sent anywhere.
    static func sealKey(_ p: Pairing) -> SymmetricKey { derive(p, info: "foxbuddy-den key v1") }
    static func derive(_ p: Pairing, info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(p.secret.utf8)), salt: Data(p.pair.utf8),
                               info: Data(info.utf8), outputByteCount: 32)
    }
    /// The status as the relay stores it: {"v":2, "box": base64(nonce + ciphertext + tag)}.
    public static func seal(_ status: [String: Any], _ p: Pairing) throws -> Data {
        let plain = try JSONSerialization.data(withJSONObject: status)
        let box = try AES.GCM.seal(plain, using: sealKey(p))
        guard let combined = box.combined else { throw CocoaError(.coderInvalidValue) }
        return try JSONSerialization.data(withJSONObject: ["v": 2, "box": combined.base64EncodedString()])
    }
    /// Opens what `seal` made (the Mac does the same, with the same code).
    public static func open(_ stored: [String: Any], _ p: Pairing) -> [String: Any]? {
        guard let b = stored["box"] as? String, let d = Data(base64Encoded: b), let box = try? AES.GCM.SealedBox(combined: d),
              let plain = try? AES.GCM.open(box, using: sealKey(p)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any]
    }

    /// The code in the Keychain, shared by the app and its widget (the app group), readable after the first
    /// unlock so the widget can send updates.
    enum Keychain {
        static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "foxbuddy.mac-link",
                                           kSecAttrAccount as String: "pairing", kSecAttrAccessGroup as String: FoxBuddy.appGroup]
        static func get() -> String? {
            var q = query; q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        static func set(_ v: String) {
            delete()
            var q = query; q[kSecValueData as String] = Data(v.utf8)
            q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(q as CFDictionary, nil)
        }
        static func delete() { SecItemDelete(query as CFDictionary) }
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
        guard let p = pairing, let body = try? seal(status(l, now: now), p) else { return }
        var r = URLRequest(url: relay, timeoutInterval: 10)
        r.httpMethod = "POST"; r.httpBody = body
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(p.pair, forHTTPHeaderField: "x-den-pair"); r.setValue(authToken(p), forHTTPHeaderField: "x-den-secret")
        let code = (try? await URLSession.shared.data(for: r)).flatMap { ($0.1 as? HTTPURLResponse)?.statusCode }
        if code == 403 {
            // paired before the status was sealed: that row is under the old key, so clear it and send again
            var d = URLRequest(url: relay, timeoutInterval: 10)
            d.httpMethod = "DELETE"
            d.setValue(p.pair, forHTTPHeaderField: "x-den-pair"); d.setValue(p.secret, forHTTPHeaderField: "x-den-secret")
            _ = try? await URLSession.shared.data(for: d)
            _ = try? await URLSession.shared.data(for: r)
        }
    }

    /// Turns it off: forgets the pairing here and on the relay.
    public static func unpair() async {
        guard let p = pairing else { return }
        pairing = nil
        var r = URLRequest(url: relay, timeoutInterval: 10)
        r.httpMethod = "DELETE"
        r.setValue(p.pair, forHTTPHeaderField: "x-den-pair")
        for key in [authToken(p), p.secret] {                            // and the first version's row, if there is one
            r.setValue(key, forHTTPHeaderField: "x-den-secret")
            _ = try? await URLSession.shared.data(for: r)
        }
    }
}
