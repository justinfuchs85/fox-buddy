import Foundation
import CryptoKit

public extension Ledger {
    /// Two copies of the den put back together without losing anything (a backup and this phone, or two
    /// devices that both logged). The rule everywhere is "keep the most":
    /// - each day's amount per habit is the larger of the two (a tap on either side counts);
    /// - good days, rest days and sketchbook pages are joined;
    /// - the den started on the earlier of the two first days;
    /// - the habit list is the one changed most recently.
    func merged(with other: Ledger) -> Ledger {
        var m = self
        let mine = habitsChanged ?? .distantPast, theirs = other.habitsChanged ?? .distantPast
        // The newer list wins whole, so a habit you deleted stays deleted, and an untouched starter list
        // (a new phone) never wins over one you've made your own.
        if theirs > mine { m.habits = other.habits }
        m.habitsChanged = max(mine, theirs) == .distantPast ? nil : max(mine, theirs)
        for (day, values) in other.amounts {
            for (id, v) in values { m.amounts[day, default: [:]][id] = max(m.amounts[day]?[id] ?? 0, v) }
        }
        m.restDays.formUnion(other.restDays)
        m.goodDays.formUnion(other.goodDays)
        for (k, page) in other.pages where m.pages[k] == nil { m.pages[k] = page }
        for (k, a) in other.asks {
            if let mine = m.asks[k] { if a.done && !mine.done { m.asks[k] = a } } else { m.asks[k] = a }   // reached stays reached
        }
        for (k, letter) in other.letters {
            // the fuller copy wins: one restored from iCloud may be missing its Health paragraphs
            if let mine = m.letters[k], mine.paragraphs.count >= letter.paragraphs.count { continue }
            m.letters[k] = letter
        }
        m.started = min(started, other.started)
        return m
    }

    /// The den without the numbers that came from Apple Health (steps, exercise minutes, sleep), for the
    /// iCloud copy: health data isn't kept in iCloud. A restored phone reads them from Apple Health again
    /// (Health keeps its own history). Good days already earned stay, being yours, not Health's.
    var withoutHealthNumbers: Ledger {
        var l = self
        let health = Set(habits.filter(\.fromHealth).map(\.id))
        l.amounts = amounts.mapValues { $0.filter { !health.contains($0.key) } }.filter { !$0.value.isEmpty }
        l.pages = pages.mapValues { p in var p = p; p.totals.removeAll { $0.source != .tap }; return p }
        l.letters = letters.mapValues { x in
            var x = x
            let drop = Set(x.health ?? [])
            x.paragraphs = x.paragraphs.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
            x.health = nil
            return x
        }
        return l
    }

    /// After a restore, once Apple Health has been read again: puts the Health lines back on the
    /// sketchbook pages it has numbers for (the backup left them out). Returns true if any page changed.
    @discardableResult
    mutating func refillHealthTotals(today: Day = Day(Date())) -> Bool {
        var changed = false
        for (k, page) in pages {
            let fresh = self.page(for: k, today: today).totals.filter { $0.source != .tap && $0.amount > 0 }
            let missing = fresh.filter { f in !page.totals.contains { $0.habitID == f.habitID } }
            guard !missing.isEmpty else { continue }
            pages[k]?.totals += missing
            changed = true
        }
        return changed
    }

    /// Anything worth keeping: a logged amount, a kept good day or a finished page. A brand-new den has none.
    var hasHistory: Bool {
        !goodDays.isEmpty || !pages.isEmpty || !asks.isEmpty || amounts.values.contains { $0.values.contains { $0 > 0 } }
    }
}

/// The den sealed for iCloud: compressed, then encrypted with a key only your own devices have (it lives
/// in iCloud Keychain, which is end-to-end encrypted), so the copy in iCloud is unreadable to anyone else,
/// Apple included. Layout: "FXB1", 8 bytes naming the key, then AES-GCM (nonce, ciphertext, tag).
public enum DenBackup {
    /// The iCloud key-value storage key the sealed den is kept under.
    public static let storeKey = "den.backup.v1"
    static let magic = Data("FXB1".utf8)

    public enum Problem: Error, Equatable { case notABackup, otherKey, unreadable }

    /// A new random key for a new backup.
    public static func newKey() -> SymmetricKey { SymmetricKey(size: .bits256) }

    /// 8 bytes that say which key sealed a backup, without giving anything away about the key itself.
    public static func keyID(_ key: SymmetricKey) -> Data {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("foxbuddy-backup key id".utf8), using: key)
        return Data(mac).prefix(8)
    }

    public static func seal(_ ledger: Ledger, key: SymmetricKey) throws -> Data {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        let json = try enc.encode(ledger)
        let packed = try (json as NSData).compressed(using: .zlib) as Data
        let box = try AES.GCM.seal(packed, using: key, authenticating: magic)
        guard let combined = box.combined else { throw Problem.unreadable }
        return magic + keyID(key) + combined
    }

    /// The key that sealed this backup, as its 8-byte ID (nil if it isn't one).
    public static func sealedWith(_ data: Data) -> Data? {
        guard data.count > 12, data.prefix(4) == magic else { return nil }
        return data.dropFirst(4).prefix(8)
    }

    public static func open(_ data: Data, key: SymmetricKey) throws -> Ledger {
        guard let id = sealedWith(data) else { throw Problem.notABackup }
        guard id == keyID(key) else { throw Problem.otherKey }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(12))
            let packed = try AES.GCM.open(box, using: key, authenticating: magic)
            let json = try (packed as NSData).decompressed(using: .zlib) as Data
            return try JSONDecoder().decode(Ledger.self, from: json)
        } catch { throw Problem.unreadable }
    }

    /// The den as a plain, readable file of your own (Settings › Save a Copy), and back again.
    public static func exportFile(_ ledger: Ledger) throws -> Data {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        return try enc.encode(ledger)
    }
    public static func importFile(_ data: Data) throws -> Ledger {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Ledger.self, from: data)
    }
}
