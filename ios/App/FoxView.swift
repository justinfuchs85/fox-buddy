import SwiftUI
import WebKit
import FoxBuddyKit

/// Narmeset, animated: the same drawings as the desktop fox, on a transparent web view.
struct FoxView: UIViewRepresentable {
    var mood: String
    var clip: String?
    var onSnapshotReady: ((WKWebView) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "fox")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false; web.backgroundColor = .clear; web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.isUserInteractionEnabled = false      // he's a picture: touches go to the SwiftUI layer over him (taps, scratches)
        web.isAccessibilityElement = true
        web.accessibilityLabel = "Narmeset the fox"
        if let url = Bundle.main.url(forResource: "den-fox", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: Bundle.main.bundleURL)
        }
        context.coordinator.web = web
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.apply()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var parent: FoxView
        weak var web: WKWebView?
        var ready = false, shownMood = "", playedClip: String?
        init(_ p: FoxView) { parent = p }

        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.body as? String == "ready" else { return }
            ready = true; apply()
            if let web { parent.onSnapshotReady?(web) }
        }
        func apply() {
            guard ready, let web else { return }
            if parent.mood != shownMood, parent.mood.allSatisfy({ $0.isLetter }) {
                shownMood = parent.mood
                web.evaluateJavaScript("setMood('\(parent.mood)')")
            }
            if parent.clip == nil { playedClip = nil }
            if let c = parent.clip, c != playedClip, c.allSatisfy({ $0.isLetter || $0 == "_" }) {
                playedClip = c
                web.evaluateJavaScript("play('\(c)')")
            }
        }
    }
}

/// Stills of each mood, saved in the app group for the widget (widgets can't run the animation).
enum FoxSnapshots {
    static let moods = ["awake", "idle", "longhaul", "waiting", "night"]
    /// Stills from partway through his clips, for the widget: how he reacts when a habit is logged there
    /// (react-<habit>), and the poses he cycles through during the day (pose-...). Name, clip, how far in.
    static let clipStills: [(String, String, Double)] = [
        ("react-steps", "tap_zoomies_idle", 0.35), ("react-exercise", "tap_tailchase_idle", 0.35),
        ("react-sleep", "stretch_idle", 0.2), ("react-read", "tap_peekaboo_idle", 0.65),
        ("react-water", "tap_hiccup_idle", 0.5), ("react-family", "tap_boop_idle", 0.65),
        ("react-done", "tap_disco_idle", 0.5), ("react-one", "tap_boop_idle", 0.8),
        ("pose-wake", "wake_idle", 0.2), ("pose-yawn", "tap_yawn_idle", 0.35), ("pose-leaf", "tap_leaf_idle", 0.8),
        ("pose-wave", "hello", 0.65), ("pose-shades", "tap_disco_idle", 0.85),
    ]

    /// The widget's own stills (w-...): him looking over at the thing a habit feeds, reading, blushing, content
    /// after a good day, and asleep. Poses in the rig's terms (den-gags.js); name, pose as JSON.
    static let poseStills: [(String, String)] = [
        ("w-glance-energy", #"{"eyes":"look","look":[-3,3],"lean":-0.08,"x":-6,"hx":-3,"tilt":-0.06,"perk":1.08}"#),
        ("w-glance-rest", #"{"eyes":"look","look":[-3,-2],"lean":-0.06,"x":-4,"hx":-2,"tilt":-0.09,"perk":1.04}"#),
        ("w-glance-spirit", #"{"eyes":"look","look":[3,3],"lean":0.08,"x":6,"hx":3,"tilt":0.06,"perk":1.08}"#),
        ("w-glance-focus", #"{"eyes":"look","look":[3,-1],"lean":0.08,"x":6,"hx":3,"tilt":0.07,"perk":1.08}"#),
        ("w-read", #"{"prop":"book","armL":[106,170],"armR":[150,170],"eyes":"look","look":[0,3],"tilt":0.05,"hy":2}"#),
        ("w-happy", #"{"eyes":"happy","mouth":"smile","blush":true,"tail":0.3,"perk":1.06}"#),
        ("w-content", #"{"eyes":"happy","mouth":"smile","blush":true,"squash":0.04,"hy":1,"tail":0.3}"#),
        ("w-sleep", #"{"build":"loaf","eyes":"closed","mouth":"w","tailFront":true,"squash":0.04,"perk":0.92}"#),
    ]

    /// Which set of stills is saved: the app's build, plus a mark that changes when the list of stills does.
    static var stamp: String { (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0") + "-w1" }
    /// Every still saved, by name (the Watch gets them all).
    static var allNames: [String] { moods + clipStills.map(\.0) + poseStills.map(\.0) }

    static func url(_ mood: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)?
            .appendingPathComponent("fox-\(mood).png")
    }

    /// Once per app version (the drawings only change with an update).
    @MainActor
    static func saveIfNeeded(from web: WKWebView) {
        let version = stamp
        guard UserDefaults.standard.string(forKey: "snapshotsFor") != version else { return }
        Task { @MainActor in
            for m in moods {
                guard let s = try? await web.evaluateJavaScript("snapshot('\(m)', 360)") as? String,
                      let comma = s.firstIndex(of: ","), let data = Data(base64Encoded: String(s[s.index(after: comma)...])),
                      let url = url(m) else { continue }
                try? data.write(to: url, options: .atomic)
            }
            for (name, clip, frac) in clipStills {
                guard let s = try? await web.evaluateJavaScript("snapClip('\(clip)', \(frac), 360)") as? String,
                      let comma = s.firstIndex(of: ","), let data = Data(base64Encoded: String(s[s.index(after: comma)...])),
                      let url = url(name) else { continue }
                try? data.write(to: url, options: .atomic)
            }
            for (name, pose) in poseStills {
                guard let s = try? await web.evaluateJavaScript("snapPose(\(pose), 360)") as? String,
                      let comma = s.firstIndex(of: ","), let data = Data(base64Encoded: String(s[s.index(after: comma)...])),
                      let url = url(name) else { continue }
                try? data.write(to: url, options: .atomic)
            }
            UserDefaults.standard.set(version, forKey: "snapshotsFor")
            WatchLink.shared.sendStillsIfNeeded()
        }
    }
}
