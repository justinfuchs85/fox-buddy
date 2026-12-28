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

    static func url(_ mood: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)?
            .appendingPathComponent("fox-\(mood).png")
    }

    /// Once per app version (the drawings only change with an update).
    @MainActor
    static func saveIfNeeded(from web: WKWebView) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        guard UserDefaults.standard.string(forKey: "snapshotsFor") != version else { return }
        Task { @MainActor in
            for m in moods {
                guard let s = try? await web.evaluateJavaScript("snapshot('\(m)', 360)") as? String,
                      let comma = s.firstIndex(of: ","), let data = Data(base64Encoded: String(s[s.index(after: comma)...])),
                      let url = url(m) else { continue }
                try? data.write(to: url, options: .atomic)
            }
            UserDefaults.standard.set(version, forKey: "snapshotsFor")
        }
    }
}
