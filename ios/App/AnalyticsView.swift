import SwiftUI
import Photos
import UIKit
import FoxBuddyKit

extension View {
    /// Counts a look at this screen in the anonymous usage numbers (just its name).
    func tracksScreen(_ name: String) -> some View {
        onAppear { Analytics.shared.log("screen", ["screen_name": name]) }
    }
}

/// Settings › Anonymous usage: the switch, and exactly what is and isn't sent.
struct AnalyticsSettings: View {
    @State private var on = Analytics.shared.enabled

    var body: some View {
        Section {
            Toggle("Share anonymous usage", isOn: $on)
                .onChange(of: on) { _, v in
                    if !v { Analytics.shared.log("setting", ["name": "usage_sharing", "value": "off"]) }
                    Task { await Analytics.shared.flush() }      // the "off" above goes out first, then nothing more
                    Analytics.shared.enabled = v
                    if v { Analytics.shared.log("setting", ["name": "usage_sharing", "value": "on"]) }
                }
        } footer: {
            Text("Which parts of the app get used, how often it's opened and for how long, so the next version spends its time on the right things. No names, no habit details, no Health numbers, nothing you wrote, and no ID that could find you: a random number made on this iPhone, replaced if you turn this off and on. Sent to Fox Buddy, then to Google Analytics without your IP address.")
        }
    }
}

/// Settings › The den wallpaper: his room, to set behind the widget, and how to make the Home Screen match it.
/// Saved straight to Photos (add-only: the app can't see what's there), where Settings › Wallpaper can find it.
/// Settings › Colour: the den's colour for the whole app, the widgets, the Watch, the wallpaper and shared
/// pictures. Picking one closes Settings and redraws the den in it.
struct TintSettings: View {
    @EnvironmentObject var den: DenModel
    var body: some View {
        Section {
            HStack(spacing: 12) {
                ForEach(DenTint.allCases) { t in
                    Button { withAnimation(.easeInOut(duration: 0.35)) { den.tint = t } } label: {
                        VStack(spacing: 6) {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color(hex: t.palette.surface))
                                .overlay(Circle().fill(Color.fgCoral).frame(width: 12, height: 12))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .stroke(t == den.tint ? Color.fgInk : Color(hex: t.palette.lineStrong), lineWidth: t == den.tint ? 2 : 1))
                                .frame(height: 52)
                            Text(t.name).font(.fg(12, .semibold, relativeTo: .caption))
                                .foregroundStyle(t == den.tint ? Color.fgInk : Color.fgMuted)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t.name)
                    .accessibilityAddTraits(t == den.tint ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        } header: { Text("Colour") } footer: {
            Text("His den, the widgets, the Watch, the wallpaper and anything you share, all in one colour.")
        }
    }
}

struct WallpaperSettings: View {
    enum Phase { case ready, saving, saved, denied, failed }
    @State private var state: Phase = .ready

    var body: some View {
        Section {
            Button { save() } label: {
                Label(state == .saved ? "Saved to Photos" : state == .saving ? "Saving…" : "Save the den wallpaper to Photos",
                      systemImage: state == .saved ? "checkmark" : "photo")
            }
            .disabled(state == .saving)
            if state == .denied {
                Button("Allow Fox Buddy to add photos") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            }
        } header: {
            Text("Home Screen")
        } footer: {
            Text(state == .denied ? "Fox Buddy needs permission to add a photo. It can only add, never see your photos."
                 : state == .failed ? "That didn't save. Try again in a moment."
                 : "His room, with him out of it: he's in the widget. Then Settings › Wallpaper › Add New Wallpaper › Photos. For the widget to sit well on it, touch and hold the Home Screen, choose Edit › Customize › Dark, and turn off dimming the wallpaper in Dark Mode. Or choose Clear or Tinted: the widget turns to glass over his room and he stays in colour.")
        }
    }

    private func save() {
        guard let image = UIImage(named: DenTint.current.wallpaper) else { state = .failed; return }
        state = .saving
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { DispatchQueue.main.async { state = .denied }; return }
            PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.creationRequestForAsset(from: image) }) { ok, _ in
                DispatchQueue.main.async {
                    state = ok ? .saved : .failed
                    if ok { Analytics.shared.log("setting", ["name": "wallpaper_saved"]) }
                }
            }
        }
    }
}

#if DEBUG
/// The widgets in the app, for screenshots (launched with -demoDen -demoWidget): the same views the widget draws,
/// on the den wallpaper, with today's made-up den.
struct WidgetPreview: View {
    @EnvironmentObject var den: DenModel
    var body: some View {
        let d = Date(), l = den.ledger, v = VitalsEngine.vitals(l, on: Day(d))
        let day = DenEntry(date: d, ledger: l, vitals: v, look: FoxLook.from(v, hour: 15), still: "w-glance-spirit", line: "Another glass. The plant noticed.")
        let night = DenEntry(date: d, ledger: l, vitals: v, look: FoxLook(mood: "night", line: "", low: nil), still: "w-sleep", line: "Shh. He's asleep. Mostly.")
        ZStack(alignment: .top) {
            Image("den-wallpaper").resizable().ignoresSafeArea()
            VStack(spacing: 16) {
                HStack(spacing: 24) { SmallView(entry: day).card(170, 170); NextUpView(entry: day).card(170, 170) }
                MediumView(entry: day).card(364, 170)
                MediumView(entry: night).card(364, 170)
                LargeView(entry: day).card(364, 382)
            }
            .scaleEffect(0.86, anchor: .top)
            .padding(.top, 54)
        }
    }
}
private extension View {
    func card(_ w: CGFloat, _ h: CGFloat) -> some View {
        padding(16).frame(width: w, height: h).background(WColor.surface).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
#endif
