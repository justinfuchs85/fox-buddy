import SwiftUI
import WatchKit
import FoxBuddyKit

@main
struct FoxBuddyWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) var delegate
    var body: some Scene {
        WindowGroup { DenWatchView() }
    }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() { WatchLink.shared.activate() }
}
