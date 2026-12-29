import SwiftUI
import FoxBuddyKit

@main
struct FoxBuddyApp: App {
    @StateObject private var den = DenModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Group {
                if den.onboarded { DenView() } else { OnboardingView() }
            }
            .environmentObject(den)
            .preferredColorScheme(.dark)
            .fontDesign(.rounded)
            .tint(Color.foxOrange)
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
                    Text("Meet Narmeset").font(.system(size: 34, weight: .heavy)).foregroundStyle(Color.cream)
                    Text("Your habits keep him well. Walk, sleep, read, drink water: each one feeds one of his four vitals, and he shows how you're doing. He never gets sick and never guilt-trips you. One good day brings him back.")
                        .font(.body.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(Color.cream.opacity(0.75))
                    Spacer()
                    Button { withAnimation { page = 1 } } label: { Text("Next").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(Color.foxOrange)
                } else {
                    Text("Steps, exercise and sleep").font(.system(size: 28, weight: .heavy)).foregroundStyle(Color.cream)
                    Text("To count these by themselves, Fox Buddy reads them from Apple Health. It only reads, it never sends your health data off this iPhone, and you can turn it off any time in Settings.")
                        .font(.body.weight(.medium)).multilineTextAlignment(.center).foregroundStyle(Color.cream.opacity(0.75))
                    Spacer()
                    Button {
                        Task { await den.connectHealth(); den.onboarded = true }
                    } label: { Text("Connect Apple Health").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent).controlSize(.large).tint(Color.foxOrange)
                    Button("Not Now") { den.onboarded = true }
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(28)
        }
    }
}
