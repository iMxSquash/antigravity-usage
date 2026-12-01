import AppKit
import SwiftUI

/// The few colors the system does not provide: Antigravity's blue as the app accent, and the
/// status colors of the menu bar ring. Everything else uses system materials and semantic colors.
enum Theme {
    /// Antigravity blue for the quota bars and the selected style tile; system controls keep the user's accent.
    /// Each step was picked to reach 3:1 against the bars' `.quaternary` track (about #D8D8D8 light,
    /// #4A4A4A dark): the website blue is too light on a light track, and too dark on a dark one.
    static var accent: Color { Color(nsColor: adaptive("accent", light: 0x1A73E8, dark: 0x5B9BF8)) }

    /// Bar fill at a low level. System orange is about 1.5:1 on a light track; this amber keeps 3:1.
    static var barLow: Color { Color(nsColor: adaptive("barLow", light: 0x8A6500, dark: 0xFF9F0A)) }

    /// Bar fill at the limit (used mode only), the ring's exhausted red, which keeps 3:1 on the track.
    static var barExhausted: Color { Color(nsColor: statusExhaustedNS) }

    // MARK: Menu bar ring

    /// AppKit colors, because the menu bar ring must be drawn as a non-template NSImage to keep its color.
    /// Light variants are darker so the ring keeps 3:1 on a light menu bar (about #DDDDDD).
    static var statusNormalNS: NSColor { adaptive("statusNormal", light: 0x1A73E8, dark: 0x4285F4) }
    static var statusLowNS: NSColor { adaptive("statusLow", light: 0x8A6500, dark: 0xFBBC04) }
    static var statusExhaustedNS: NSColor { adaptive("statusExhausted", light: 0xC5221F, dark: 0xFC413D) }

    /// Neutral for the colored menu bar ring (track and mark), resolved per menu bar appearance.
    static var primaryTextNS: NSColor { adaptive("primaryText", light: 0x121317, dark: 0xF8F9FC) }

    // MARK: Helpers

    private static func adaptive(_ name: String, light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: NSColor.Name(name)) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? rgb(dark) : rgb(light)
        }
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        let channelMax: CGFloat = 255
        return NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / channelMax,
            green: CGFloat((hex >> 8) & 0xFF) / channelMax,
            blue: CGFloat(hex & 0xFF) / channelMax,
            alpha: 1
        )
    }
}
