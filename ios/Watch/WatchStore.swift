import Foundation
import WidgetKit
import FoxBuddyKit

/// The Watch's copy of today's den and his stills, in the Watch's own app group folder, so the app and the
/// complications read the same thing. (The real ledger stays on the iPhone.)
enum WatchStore {
    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)
    }
    static func load() -> WatchDen? {
        guard let u = folder?.appendingPathComponent("watch-den.json"), let d = try? Data(contentsOf: u) else { return nil }
        return WatchDen.decode(d)
    }
    static func save(_ den: WatchDen) { if let d = den.encoded() { save(d) } }
    static func save(_ data: Data) {
        guard WatchDen.decode(data) != nil, let u = folder?.appendingPathComponent("watch-den.json") else { return }
        try? data.write(to: u, options: .atomic)
        WidgetCenter.shared.reloadAllTimelines()
        DispatchQueue.main.async { NotificationCenter.default.post(name: .watchDenChanged, object: nil) }
    }
    static func still(_ name: String) -> URL? { folder?.appendingPathComponent("fox-\(name).png") }
    static func stillData(_ names: [String]) -> Data? {
        names.lazy.compactMap { still($0) }.compactMap { try? Data(contentsOf: $0) }.first
    }

    /// A reaction still for a minute after logging, like the iPhone widget.
    static func react(_ still: String) {
        let d = UserDefaults(suiteName: FoxBuddy.appGroup)
        d?.set(still, forKey: "reaction"); d?.set(Date().addingTimeInterval(60).timeIntervalSince1970, forKey: "reactionUntil")
    }
    static func reaction(at date: Date = Date()) -> String? {
        let d = UserDefaults(suiteName: FoxBuddy.appGroup)
        guard let s = d?.string(forKey: "reaction"), (d?.double(forKey: "reactionUntil") ?? 0) > date.timeIntervalSince1970 else { return nil }
        return s
    }
}

extension Notification.Name {
    static let watchDenChanged = Notification.Name("watchDenChanged")
}
