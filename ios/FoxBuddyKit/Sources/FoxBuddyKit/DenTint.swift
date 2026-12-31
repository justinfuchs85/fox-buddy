import Foundation

/// The colour of his den, and of everything around it: the app, the widgets, the Watch, the wallpaper and
/// shared pictures. Every option stays dark, so his cream lines and coral fur read the same on all of them.
/// Only the room changes colour; ink, coral and sage are the same everywhere.
public enum DenTint: String, CaseIterable, Codable, Sendable, Identifiable {
    case navy, pine, rose, rust

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .navy: return "Den navy"
        case .pine: return "Pine"
        case .rose: return "Rose"
        case .rust: return "Rust"
        }
    }

    /// The colours that change, as 0xRRGGBB.
    public struct Palette: Equatable, Sendable {
        public var surface, raised, sunk, muted, line, lineStrong, coralSoft, sageSoft: UInt32
    }

    public var palette: Palette {
        switch self {
        case .navy: return Palette(surface: 0x0A2939, raised: 0x11354B, sunk: 0x071F2C, muted: 0xB3C2C8,
                                   line: 0x1F4559, lineStrong: 0x6A8798, coralSoft: 0x3B2F2C, sageSoft: 0x163D36)
        case .pine: return Palette(surface: 0x13332A, raised: 0x1A4236, sunk: 0x0C251E, muted: 0xB6C9BE,
                                   line: 0x28493D, lineStrong: 0x6F9384, coralSoft: 0x3D2E26, sageSoft: 0x1E4A3A)
        case .rose: return Palette(surface: 0x3B1E2C, raised: 0x4A2738, sunk: 0x2A1420, muted: 0xD7BCC8,
                                   line: 0x5A3347, lineStrong: 0xA07C8E, coralSoft: 0x4E2A2C, sageSoft: 0x2E3530)
        case .rust: return Palette(surface: 0x3A2216, raised: 0x482C1D, sunk: 0x2A180E, muted: 0xDCC5B2,
                                   line: 0x583826, lineStrong: 0xA0826C, coralSoft: 0x52301F, sageSoft: 0x2C3424)
        }
    }

    /// The den wallpaper for this colour, in the app's assets.
    public var wallpaper: String { self == .navy ? "den-wallpaper" : "den-wallpaper-\(rawValue)" }

    static let key = "denTint"

    /// The chosen colour, shared with the widget through the app group. Navy until someone picks another.
    public static var current: DenTint {
        get { (UserDefaults(suiteName: FoxBuddy.appGroup)?.string(forKey: key)).flatMap(DenTint.init(rawValue:)) ?? .navy }
        set { UserDefaults(suiteName: FoxBuddy.appGroup)?.set(newValue.rawValue, forKey: key) }
    }
}
