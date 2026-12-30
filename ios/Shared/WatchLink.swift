import Foundation
import WatchConnectivity
import WidgetKit
import FoxBuddyKit

/// The phone and the Watch talking (WatchConnectivity: direct, over Bluetooth or Wi-Fi, never a server).
///
/// - Phone → Watch: today's den (`WatchDen`, as the application context: only the latest is kept), and the
///   fox stills, as files, once per app version.
/// - Watch → Phone: habits logged on the Watch (`WatchTap`), as a message when the phone can be reached
///   (which wakes the iPhone app in the background), queued otherwise.
final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()
    private var session: WCSession? { WCSession.isSupported() ? WCSession.default : nil }
    /// An Apple Watch is paired with this iPhone and has the app (for the anonymous daily numbers).
    var paired: Bool {
        #if os(iOS)
        guard let s = session, s.activationState == .activated else { return false }
        return s.isPaired && s.isWatchAppInstalled
        #else
        return true
        #endif
    }

    func activate() {
        guard let s = session else { return }
        s.delegate = self
        s.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        #if os(iOS)
        if state == .activated { DispatchQueue.main.async { self.sendLatest(); self.sendStillsIfNeeded() } }
        #else
        if state == .activated, let d = session.receivedApplicationContext["den"] as? Data { WatchStore.save(d) }
        #endif
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }     // switched to another Watch
    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.sendLatest(); self.sendStillsIfNeeded() }
    }

    private var ready: Bool {
        guard let s = session, s.activationState == .activated else { return false }
        return s.isPaired && s.isWatchAppInstalled
    }

    /// Today's den, to the Watch and its complications. Called after every change on the phone.
    func send(_ ledger: Ledger) {
        guard ready, let s = session, let data = WatchDen.from(ledger).encoded() else { return }
        try? s.updateApplicationContext(["den": data])
        if s.isComplicationEnabled, s.remainingComplicationUserInfoTransfers > 0 {
            s.transferCurrentComplicationUserInfo(["den": data])     // a faster lane while a complication is on the face
        }
    }
    func sendLatest() { send(LedgerStore.shared().load()) }

    /// His stills (rendered on the phone from his drawings), so the Watch shows the same fox.
    func sendStillsIfNeeded() {
        guard ready, let s = session else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let d = UserDefaults.standard
        guard d.string(forKey: "watchStillsFor") != version,
              d.string(forKey: "snapshotsFor") == version else { return }   // not until the phone has made them
        let names = FoxSnapshots.moods + FoxSnapshots.clipStills.map(\.0)
        for n in names { if let u = FoxSnapshots.url(n), FileManager.default.fileExists(atPath: u.path) { s.transferFile(u, metadata: ["still": n]) } }
        d.set(version, forKey: "watchStillsFor")
    }

    /// A habit logged on the Watch: applied to the den here (even with the app in the background), then the
    /// app (if it's open), the widget and the Watch hear about it.
    private func apply(_ p: [String: Any]) {
        guard let tap = WatchTap(p) else { return }
        var changed = false, reaction: (still: String, line: String)?
        let l = LedgerStore.shared().update { l in
            let h = l.habits.first { $0.id == tap.habit }
            let before = h.map { l.completion($0, on: tap.day) } ?? 0, wasGood = l.isGood(tap.day)
            changed = tap.apply(to: &l)
            guard changed, let h else { return }
            if l.completion(h, on: tap.day) > before, tap.day == Day(Date()) { reaction = WidgetReaction.after(logging: h, in: l, on: tap.day, wasGood: wasGood) }
        }
        guard changed else { send(l); return }
        UsageStore.shared().record(.init(at: Date(), kind: .watchLog, detail: tap.habit))
        Analytics.shared.log("habit_logged", ["where": "watch", "habit": Analytics.habitKind(tap.habit)])
        if let reaction { WidgetReaction.set(reaction.still, line: reaction.line) }
        WidgetCenter.shared.reloadAllTimelines()
        DenNotifications.refresh(l)
        send(l)
        DispatchQueue.main.async { NotificationCenter.default.post(name: .denChangedElsewhere, object: nil) }
        Task { await MacLink.push(l) }
    }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        apply(message)
        replyHandler(["den": WatchDen.from(LedgerStore.shared().load()).encoded() ?? Data()])
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { apply(userInfo) }

    #else

    /// The phone's latest den.
    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        if let d = context["den"] as? Data { WatchStore.save(d) }
    }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        if let d = userInfo["den"] as? Data { WatchStore.save(d) }
    }
    /// His stills, kept where the complications can read them too.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard let name = file.metadata?["still"] as? String, name.range(of: #"^[a-z0-9-]+$"#, options: .regularExpression) != nil,
              let dest = WatchStore.still(name) else { return }
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.copyItem(at: file.fileURL, to: dest)
        DispatchQueue.main.async { NotificationCenter.default.post(name: .denChangedElsewhere, object: nil) }
    }

    /// Sends a tap to the phone: straight away if it's reachable, otherwise queued until it is.
    func send(_ tap: WatchTap) {
        guard let s = session, s.activationState == .activated else { return }
        if s.isReachable {
            s.sendMessage(tap.payload, replyHandler: { reply in
                if let d = reply["den"] as? Data { WatchStore.save(d) }
            }, errorHandler: { _ in s.transferUserInfo(tap.payload) })
        } else {
            s.transferUserInfo(tap.payload)
        }
    }
    #endif
}

extension Notification.Name {
    /// The den was changed somewhere else (the Watch, or a still arrived): read it again.
    static let denChangedElsewhere = Notification.Name("denChangedElsewhere")
}
