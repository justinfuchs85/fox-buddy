import SwiftUI
import FoxBuddyKit

@main
struct FoxBuddyApp: App {
    @StateObject private var den = DenModel()
    @Environment(\.scenePhase) private var phase

    init() { Foxglove.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            Group {
                if den.onboarded { DenView() } else { OnboardingView() }
            }
            .environmentObject(den)
            .preferredColorScheme(.dark)
            .font(.fgBody)
            .tint(Color.fgCoralText)
            .onAppear { den.health.watchInBackground() }
        }
        .onChange(of: phase) { _, p in if p == .active { den.refresh() } }
    }
}

/// First run: what the den is, and Apple Health, asked for only after saying what it's for.
struct OnboardingView: View {
    @EnvironmentObject var den: DenModel
    @State private var page = 0

    var body: some View {
        ZStack {
            DenBackground().ignoresSafeArea()
            VStack(spacing: 18) {
                FoxView(mood: page == 0 ? "awake" : "idle", clip: nil).frame(height: 240)
                if page == 0 {
                    Text("Meet Narmeset").font(.fgAppTitle).tracking(-0.85).foregroundStyle(Color.fgInk)
                    Text("Your habits keep him well. Walk, sleep, read, drink water: each one feeds one of his four vitals, and he shows how you're doing. He never gets sick and never guilt-trips you. One good day brings him back.")
                        .font(.fgBody).lineSpacing(4).multilineTextAlignment(.center).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Button("Next") { withAnimation { page = 1 } }
                        .buttonStyle(DraftedButtonStyle(kind: .primary))
                } else {
                    Text("Steps, exercise and sleep").font(.fgAppTitle).tracking(-0.85).foregroundStyle(Color.fgInk)
                    Text("To count these by themselves, Fox Buddy reads them from Apple Health. It only reads, it never sends your health data off this iPhone, and you can turn it off any time in Settings.")
                        .font(.fgBody).lineSpacing(4).multilineTextAlignment(.center).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Button {
                        Task { await den.connectHealth(); den.onboarded = true }
                    } label: { Text("Connect Apple Health") }
                        .buttonStyle(DraftedButtonStyle(kind: .primary))
                    Button("Not now") { den.onboarded = true }
                        .buttonStyle(DraftedButtonStyle(kind: .link))
                }
            }
            .padding(28)
        }
    }
}
