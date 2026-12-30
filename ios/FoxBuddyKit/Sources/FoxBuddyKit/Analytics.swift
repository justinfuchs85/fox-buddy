import Foundation

// Anonymous usage numbers: which parts of the app get used, how often it's opened and for how long. On by
// default, with an off switch (Settings › Anonymous usage). It's built to know nothing about the person:
//
//   - No Google code in the app, no advertising ID and no device ID. Each install makes up a random ID, used only
//     for this. Turning sharing off deletes it, and turning it back on makes a new one.
//   - Events say what happened, never what's in it: "a habit was logged, water, from the widget". No habit names
//     you typed, no amounts, no Health numbers, no journal or letter text, no times beyond when it was sent.
//   - They're batched on the phone and sent to Fox Buddy's own endpoint (Supabase), which passes them to Google
//     Analytics through its Measurement Protocol. Google sees the endpoint, never the phone's IP address.
//
// Events are queued in the app group, so the widget and the app share one queue. The app sends it when it opens
// and when it goes to the background.

public final class Analytics: @unchecked Sendable {
    public static let shared = Analytics()
    public static var endpoint = URL(string: "https://euraxlqknuisazehpsla.supabase.co/functions/v1/foxbuddy-usage")!

    private let store: UserDefaults?
    private let lock = NSLock()
    private var sending = false              // one send at a time, so a batch never goes twice
    private var soon: Task<Void, Never>?
    /// While the app is open: send a few seconds after the last event (the widget sends straight away).
    public var sendSoon = false
    static let maxQueue = 400, maxBatch = 50

    public init(store: UserDefaults? = UserDefaults(suiteName: FoxBuddy.appGroup)) { self.store = store }

    /// Sharing is on unless it's been turned off.
    public var enabled: Bool {
        get { store?.object(forKey: "analyticsOn") as? Bool ?? true }
        set {
            store?.set(newValue, forKey: "analyticsOn")
            if !newValue { store?.removeObject(forKey: "analyticsID"); store?.removeObject(forKey: "analyticsQueue") }
        }
    }

    /// This install's random ID (made on first use; nothing else ever uses it).
    var installID: String {
        if let id = store?.string(forKey: "analyticsID") { return id }
        let id = UUID().uuidString.lowercased()
        store?.set(id, forKey: "analyticsID")
        return id
    }

    public struct Event: Codable, Equatable {
        public var name: String
        public var params: [String: String]
        public var at: Double            // seconds since 1970
    }

    /// Only these names and short, plain values go anywhere: anything else is dropped here, before it's queued.
    static let names: Set<String> = [
        "app_open", "app_close", "screen", "habit_logged", "habit_untapped", "good_day", "piece_drawn", "ask_reached",
        "letter_opened", "object_opened", "fox_tapped", "fox_scratched", "game_played", "tour", "setting", "daily_state",
    ]
    static func clean(_ params: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in params.prefix(12) where k.range(of: #"^[a-z_]{1,24}$"#, options: .regularExpression) != nil {
            out[k] = String(v.prefix(40))
        }
        return out
    }

    /// The kind of habit, never its name: one of the starters, or "custom" for one you made.
    public static func habitKind(_ id: String) -> String {
        ["steps", "exercise", "sleep", "read", "water", "family"].contains(id) ? id : "custom"
    }

    /// Queue one event (nothing happens when sharing is off).
    public func log(_ name: String, _ params: [String: String] = [:], at date: Date = Date()) {
        guard enabled, Self.names.contains(name) else { return }
        var p = Self.clean(params)
        if let s = store?.string(forKey: "analyticsSession") { p["session_id"] = s }
        #if DEBUG
        p["debug_mode"] = "1"            // your own Xcode builds show up in GA's DebugView, and nobody else's do
        #endif
        lock.withLock {
            var q = queue
            q.append(Event(name: name, params: p, at: date.timeIntervalSince1970))
            if q.count > Self.maxQueue { q.removeFirst(q.count - Self.maxQueue) }
            queue = q
        }
        if sendSoon {
            soon?.cancel()
            soon = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                await self?.flush()
            }
        }
    }

    var queue: [Event] {
        get { (store?.data(forKey: "analyticsQueue")).flatMap { try? JSONDecoder().decode([Event].self, from: $0) } ?? [] }
        set { store?.set(try? JSONEncoder().encode(newValue), forKey: "analyticsQueue") }
    }

    // MARK: visits

    /// The app came to the front: a new visit starts now, so everything from here carries its ID.
    public func began(at date: Date = Date()) {
        guard enabled else { return }
        store?.set(String(Int(date.timeIntervalSince1970)), forKey: "analyticsSession")
        store?.set(date.timeIntervalSince1970, forKey: "analyticsSessionStart")
        sendSoon = true
    }
    /// Where the visit came from (the icon, the widget, a notification), once that's known.
    public func opened(from source: String, at date: Date = Date()) {
        guard enabled else { return }
        if store?.object(forKey: "analyticsSessionStart") == nil { began(at: date) }
        log("app_open", ["source": source], at: date)
    }
    /// The app went to the background: how long the visit lasted.
    public func closed(at date: Date = Date()) {
        guard enabled, let start = store?.object(forKey: "analyticsSessionStart") as? Double else { return }
        let ms = max(0, Int((date.timeIntervalSince1970 - start) * 1000))
        sendSoon = false
        soon?.cancel()
        log("app_close", ["engagement_time_msec": String(min(ms, 6 * 3600 * 1000))], at: date)
        store?.removeObject(forKey: "analyticsSessionStart")
    }

    // MARK: sending

    /// Sends what's queued, a batch at a time; anything that fails stays queued for next time.
    public func flush() async {
        guard enabled else { return }
        let mine: Bool = lock.withLock { if sending { return false }; sending = true; return true }
        guard mine else { return }
        defer { lock.withLock { sending = false } }
        while true {
            let batch: [Event] = lock.withLock { Array(queue.prefix(Self.maxBatch)) }
            guard !batch.isEmpty else { return }
            let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
            let body: [String: Any] = ["id": installID, "app_version": version,
                                       "events": batch.map { ["name": $0.name, "params": $0.params, "at": $0.at] }]
            var req = URLRequest(url: Self.endpoint, timeoutInterval: 20)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
            guard let (_, resp) = try? await URLSession.shared.data(for: req),
                  let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) || code == 400 else { return }
            // sent (or refused as malformed, which retrying won't fix): take it off the queue
            lock.withLock { var q = queue; q.removeFirst(min(batch.count, q.count)); queue = q }
        }
    }
}
