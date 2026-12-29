import SwiftUI
import FoxBuddyKit

/// Pairing the den with the desktop fox: shows the code to enter on the Mac, says exactly what's shared, and
/// turns it off again.
struct MacLinkView: View {
    @EnvironmentObject var den: DenModel
    @State private var pairing = MacLink.pairing
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Narmeset on your Mac can mention the den: \"Water's behind, by the way\" in the afternoon, \"One more and today counts\" before dinner, a good day locked in, and what he found this morning.")
                    .font(.fgBody).lineSpacing(4).foregroundStyle(Color.fgInk).fixedSize(horizontal: false, vertical: true)

                RuledHeader(title: "What's shared").padding(.top, 32)
                VStack(alignment: .leading, spacing: 10) {
                    bullet("Today's habits by name, done or not. For the ones you tap, how many (4 of 6 glasses).")
                    bullet("Whether today is a good day yet, or one habit away, and how far the next part of his room is.")
                    bullet("Today's find.")
                    bullet("Not shared: any Apple Health number (steps, minutes, hours of sleep), past days, or the usage record.")
                }
                .padding(.top, 14)
                Text("It goes to Fox Buddy's relay (a Supabase function) under your pairing code, and only something with the same code can read it. Turning this off deletes it there.")
                    .font(.fgBodySmall).foregroundStyle(Color.fgMuted).padding(.top, 14).fixedSize(horizontal: false, vertical: true)

                if let p = pairing {
                    RuledHeader(title: "Your pairing code").padding(.top, 32)
                    Text(p.code).font(.fg(20, .bold)).monospaced().tracking(1).foregroundStyle(Color.fgInk)
                        .textSelection(.enabled).padding(.top, 14)
                    Text("On the Mac: Fox Buddy's menu › iPhone Den › Pair with iPhone…, then paste this. Copy it here and it's on your Mac's clipboard too (Universal Clipboard).")
                        .font(.fgBodySmall).foregroundStyle(Color.fgMuted).padding(.top, 8).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 24) {
                        Button(copied ? "Copied" : "Copy the code") { UIPasteboard.general.string = p.code; copied = true }
                            .buttonStyle(DraftedButtonStyle(kind: .outline)).fixedSize()
                        Button("Turn it off") {
                            Task { await MacLink.unpair(); pairing = nil }
                        }
                        .buttonStyle(DraftedButtonStyle(kind: .link))
                    }
                    .padding(.top, 18)
                } else {
                    Button("Pair with my Mac") {
                        let p = MacLink.Pairing.random()
                        MacLink.pairing = p; pairing = p
                        Task { await MacLink.push(den.ledger) }
                    }
                    .buttonStyle(DraftedButtonStyle(kind: .primary)).padding(.top, 32)
                }
            }
            .padding(20)
        }
        .background(Color.fgSurface.ignoresSafeArea())
        .navigationTitle("Your Mac")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func bullet(_ t: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(Color.fgSage).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
            Text(t).font(.fgBodySmall).foregroundStyle(Color.fgInk).fixedSize(horizontal: false, vertical: true)
        }
    }
}
