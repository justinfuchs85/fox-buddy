import SwiftUI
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
struct WallpaperSettings: View {
    var body: some View {
        Section {
            ShareLink(item: Image("den-wallpaper"), preview: SharePreview("His den", image: Image("den-wallpaper"))) {
                Label("Save the den wallpaper", systemImage: "photo")
            }
            .simultaneousGesture(TapGesture().onEnded { Analytics.shared.log("setting", ["name": "wallpaper_saved"]) })
        } header: {
            Text("Home Screen")
        } footer: {
            Text("His room, with him out of it: he's in the widget. Choose Save Image, then set it in Settings › Wallpaper. For the widget to blend in, touch and hold the Home Screen, choose Edit › Customize › Dark, and turn off dimming the wallpaper in Dark Mode. Or choose Tinted, Dark, with a soft sage colour: everything turns to glass over his room, and he stays in colour.")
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
