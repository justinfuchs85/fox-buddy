import SwiftUI
import UserNotifications
import FoxBuddyKit

@main
struct FoxBuddyApp: App {
    @StateObject private var den = DenModel()
    @Environment(\.scenePhase) private var phase

    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() { Foxglove.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-demoWidget") { WidgetPreview() }
                else if den.onboarded { DenView() } else { OnboardingView() }
                #else
                if den.onboarded { DenView() } else { OnboardingView() }
                #endif
            }
            .id(den.tint)   // a new colour redraws everything in it
            .environmentObject(den)
            .preferredColorScheme(.dark)
            .font(.fgBody)
            .tint(Color.fgCoralText)
            .onAppear { AppDelegate.den = den; den.health.watchInBackground(); den.sessionStarted() }
            .onOpenURL { url in if url.host == "widget" { den.pendingSource = "widget" } }
        }
        .onChange(of: phase) { _, p in
            if p == .active { den.sessionStarted(); den.refresh() }
            if p == .background { den.sessionEnded() }
        }
    }
}

/// Notes which notification opened the app, for the usage log, and shows notifications even while it's open.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static weak var den: DenModel?
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        WatchLink.shared.activate()               // early, so a tap on the Watch can wake the app and be logged
        return true
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let source = response.notification.request.content.userInfo["source"] as? String ?? "notification"
        await MainActor.run { AppDelegate.den?.pendingSource = source; UserDefaults.standard.set(source, forKey: "pendingSource") }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

/// First run: what the den is, and Apple Health, asked for only after saying what it's for.
struct OnboardingView: View {
    @EnvironmentObject var den: DenModel
    @State private var page = 0

    var body: some View {
        ZStack {
            DenBackground().ignoresSafeArea()
            VStack(spacing: 18) {
                FoxView(mood: page == 1 ? "idle" : "awake", clip: nil).frame(height: 240)
                if page == 0 {
                    Text("Meet Narmeset").font(.fgAppTitle).tracking(-0.85).foregroundStyle(Color.fgInk)
                    Text("Other trackers keep score. Narmeset keeps you company. Your habits keep him well, and he never holds a bad day against you.")
                        .font(.fgBody).lineSpacing(4).multilineTextAlignment(.center).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Button("Next") { withAnimation { page = 1 } }
                        .buttonStyle(DraftedButtonStyle(kind: .primary))
                } else if page == 1 {
                    Text("Steps, exercise and sleep").font(.fgAppTitle).tracking(-0.85).foregroundStyle(Color.fgInk)
                    Text("To count these by themselves, Fox Buddy reads them from Apple Health. It only reads, it never sends your health data off this iPhone, and you can turn it off any time in Settings.")
                        .font(.fgBody).lineSpacing(4).multilineTextAlignment(.center).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Button {
                        Task { await den.connectHealth(); withAnimation { page = 2 } }
                    } label: { Text("Connect Apple Health") }
                        .buttonStyle(DraftedButtonStyle(kind: .primary))
                    Button("Not now") { withAnimation { page = 2 } }
                        .buttonStyle(DraftedButtonStyle(kind: .link))
                } else {
                    Text("Two notifications, both rare").font(.fgAppTitle).tracking(-0.85).foregroundStyle(Color.fgInk)
                        .multilineTextAlignment(.center)
                    Text("At 7 pm, only on a day when one more habit would make it a good day. At 8 am, only when yesterday added something to his room. Nothing else, ever.")
                        .font(.fgBody).lineSpacing(4).multilineTextAlignment(.center).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Button {
                        Task {
                            let ok = await DenNotifications.ask()
                            DenNotifications.evening = ok; DenNotifications.piece = ok
                            den.onboarded = true; den.scheduleHeadsUp()
                        }
                    } label: { Text("Turn them on") }
                        .buttonStyle(DraftedButtonStyle(kind: .primary))
                    Button("Not now") { den.onboarded = true }
                        .buttonStyle(DraftedButtonStyle(kind: .link))
                    Text("Fox Buddy also counts which parts of the app get used, anonymously: no names, no habit details, nothing that could find you. Settings › Share anonymous usage turns it off.")
                        .font(.fg(12, .semibold, relativeTo: .caption)).multilineTextAlignment(.center).foregroundStyle(Color.fgMuted)
                        .padding(.top, 8)
                }
            }
            .padding(28)
        }
    }
}
