import Foundation

// Reasons to come back: something new in his den each day, a nudge only when it can tip the day, and a
// record of when the app actually gets opened (kept on the phone, for studying your own habits).

// MARK: today's find

/// Something he found, left out or that turned up overnight. One a day, the same for everyone on that date,
/// and only there that day.
public struct Find: Equatable, Sendable {
    public enum Spot: String, Sendable { case desk, floor, window }
    /// Its drawing in the asset catalog: "find-<id>".
    public let id: String
    public let spot: Spot
    public let line: String
    /// What it is ("a sock"), for the sketchbook's list.
    public let name: String
    /// The widget's hint ("Something's on his desk").
    public var hint: String {
        switch spot {
        case .desk: return "Something's on his desk"
        case .floor: return "He found something"
        case .window: return "Look out the window"
        }
    }

    public static let all: [Find] = [
        Find(id: "sock", spot: .floor, line: "Found a sock. Not yours, he thinks.", name: "a sock"),
        Find(id: "acorn", spot: .floor, line: "An acorn. He's saving it for later. Possibly forever.", name: "an acorn"),
        Find(id: "airplane", spot: .floor, line: "Someone threw a paper airplane in. He's not saying who.", name: "a paper airplane"),
        Find(id: "note", spot: .desk, line: "He left you a note. It says \"water\". That's the whole note.", name: "a note"),
        Find(id: "tea", spot: .desk, line: "He made tea. He doesn't drink tea. It's the thought.", name: "a cup of tea"),
        Find(id: "pinecone", spot: .floor, line: "A pinecone. He's very proud of it.", name: "a pinecone"),
        Find(id: "letter", spot: .desk, line: "A letter came. He hasn't opened it. He likes the envelope.", name: "a letter"),
        Find(id: "feather", spot: .floor, line: "A feather blew in. He's pretending it's his.", name: "a feather"),
        Find(id: "duck", spot: .desk, line: "A rubber duck. He's been explaining his problems to it.", name: "a rubber duck"),
        Find(id: "mitten", spot: .floor, line: "One mitten. The search for the other one continues.", name: "a mitten"),
        Find(id: "postcard", spot: .desk, line: "A postcard from somewhere warm. He's not jealous.", name: "a postcard"),
        Find(id: "marble", spot: .floor, line: "A marble. He lost his, so this works out.", name: "a marble"),
        Find(id: "dandelion", spot: .floor, line: "A dandelion. He's already made the wish.", name: "a dandelion"),
        Find(id: "crumple", spot: .floor, line: "A crumpled drawing. He says it's not ready to be seen.", name: "a crumpled drawing"),
        Find(id: "key", spot: .floor, line: "A key. To what, nobody knows.", name: "a key"),
        Find(id: "crane", spot: .desk, line: "He folded a paper crane. It took him all night.", name: "a paper crane"),
        Find(id: "candle", spot: .desk, line: "He lit a candle. Mostly for the mood.", name: "a candle"),
        Find(id: "ball", spot: .floor, line: "A tennis ball. He's being very casual about it.", name: "a tennis ball"),
        Find(id: "rain", spot: .window, line: "Rain on the window. Good day to stay in, he says.", name: "rain"),
        Find(id: "moon", spot: .window, line: "He stayed up to watch the moon. Worth it.", name: "the moon"),
    ]
    /// Winter-only: snow in the window.
    public static let snow = Find(id: "snow", spot: .window, line: "Snow overnight. He's been staring at it for an hour.", name: "snow")

    /// The find for a day: picked from the list by the date (so it's the same however often you open the
    /// app), with snow some winter days and never the same thing two days running.
    public static func of(_ day: Day) -> Find {
        let today = base(day), yesterday = base(day.adding(-1))
        guard today.find == yesterday.find else { return today.find }
        return all[(today.index + 1) % all.count]                     // never the same thing two days running
    }

    private static func base(_ day: Day) -> (find: Find, index: Int) {
        let n = day.key.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        let i = Int(n % UInt64(all.count))
        let month = Int(day.key.dropFirst(5).prefix(2)) ?? 1
        if [12, 1, 2].contains(month), n % 5 == 0 { return (snow, i) }
        return (all[i], i)
    }
}

// MARK: the evening nudge

public extension Ledger {
    /// True when today isn't a good day yet, isn't a rest day, and finishing any one more habit would make it
    /// one: the only time the evening nudge is worth sending.
    func oneAway(on day: Day) -> Bool {
        let hs = activeHabits
        guard !hs.isEmpty, !isRestDay(day), let now = dayCompletion(on: day), now < 0.5 else { return false }
        let best = hs.map { 1 - completion($0, on: day) }.max() ?? 0
        return now + best / Double(hs.count) >= 0.5
    }
}

// MARK: when the app gets opened

/// A plain record of opening the app and logging habits, kept in the app group on the phone. Nothing is
/// sent anywhere; it's there to look at (and export) to see when the habit of opening it really happens.
public struct UsageLog: Codable, Equatable, Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case open        // the den came on screen; `source` says from where
            case close       // it went to the background; `seconds` is how long it was open
            case log         // a habit was logged in the app
            case widgetLog   // ... or from the widget
            case watchLog    // ... or on the Apple Watch
            case game        // one of the "Take a minute" games; `detail` is which, `seconds` how long
        }
        public var at: Date
        public var kind: Kind
        /// For opens: "icon", "widget", "notification:evening", "notification:piece". For logs: the habit id.
        public var detail: String
        public var seconds: Double?
        public init(at: Date, kind: Kind, detail: String = "", seconds: Double? = nil) {
            self.at = at; self.kind = kind; self.detail = detail; self.seconds = seconds
        }
    }
    public var events: [Event] = []
    public init() {}

    public mutating func add(_ e: Event) {
        events.append(e)
        if events.count > 20_000 { events.removeFirst(events.count - 20_000) }      // years of normal use
    }

    public var opens: [Event] { events.filter { $0.kind == .open } }

    /// Days with at least one open, most recent `days` days (oldest first), as (day, opens that day).
    public func openDays(_ days: Int, today: Day, calendar: Calendar = .current) -> [(Day, Int)] {
        var counts: [String: Int] = [:]
        for e in opens { counts[Day(e.at, calendar: calendar).key, default: 0] += 1 }
        return (0..<days).reversed().map { b in let d = today.adding(-b, calendar: calendar); return (d, counts[d.key] ?? 0) }
    }

    /// Opens by hour of the day, 0...23.
    public func opensByHour(calendar: Calendar = .current) -> [Int] {
        var h = Array(repeating: 0, count: 24)
        for e in opens { h[calendar.component(.hour, from: e.at)] += 1 }
        return h
    }

    /// Opens by where they came from.
    public func opensBySource() -> [String: Int] {
        opens.reduce(into: [:]) { $0[$1.detail.isEmpty ? "icon" : $1.detail, default: 0] += 1 }
    }

    /// The middle session length, in seconds.
    public var medianSession: Double? {
        let s = events.compactMap { $0.kind == .close ? $0.seconds : nil }.sorted()
        return s.isEmpty ? nil : s[s.count / 2]
    }

    /// One row per event, for a spreadsheet.
    public func csv() -> String {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; f.timeZone = .current
        return "time,event,detail,seconds\n" + events.map {
            "\(f.string(from: $0.at)),\($0.kind.rawValue),\($0.detail),\($0.seconds.map { String(format: "%.0f", $0) } ?? "")"
        }.joined(separator: "\n") + "\n"
    }
}

/// Reads and appends to the usage log in the app group (safe to call from the app and the widget).
public struct UsageStore: Sendable {
    let url: URL
    public init(url: URL) { self.url = url }
    public static func shared() -> UsageStore {
        let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return UsageStore(url: dir.appendingPathComponent("usage.json"))
    }
    public func load() -> UsageLog {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(UsageLog.self, from: $0) } ?? UsageLog()
    }
    public func record(_ e: UsageLog.Event) {
        let c = NSFileCoordinator()
        var err: NSError?
        c.coordinate(writingItemAt: url, options: .forMerging, error: &err) { u in
            var log = (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode(UsageLog.self, from: $0) } ?? UsageLog()
            log.add(e)
            if let data = try? JSONEncoder().encode(log) { try? data.write(to: u, options: .atomic) }
        }
    }
    public func clear() { try? FileManager.default.removeItem(at: url) }
}
