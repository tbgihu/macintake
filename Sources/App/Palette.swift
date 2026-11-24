import AppKit
import SwiftUI

/// The two sources' colours, everywhere they appear: chart, legend, live power. Mint for the battery, blue for
/// the adapter, each a shade darker in light mode so they keep their contrast on white.
enum Palette {
    static let battery = dynamic(light: 0x0F9D74, dark: 0x4BE3B0)
    static let adapter = dynamic(light: 0x2F6FE0, dark: 0x5C9DFF)
    /// Asleep on battery, estimated: the battery's colour, faint.
    static let estimated = battery.opacity(0.38)
    /// Charging, in the live figure's legend only: neutral, since it is not use and is never plotted.
    static let charging = Color.secondary.opacity(0.55)
    /// Time asleep or off, behind the chart's bars: a faint neutral band.
    static let unmeasured = Color.secondary.opacity(0.14)

    /// Warning marks and the tint of a warning banner (`StatusText.warning`): an orange dark enough on white, light
    /// enough on black, where the system orange reads at 2.2:1 on white.
    static let warning = dynamic(light: StatusText.warning.light.hex, dark: StatusText.warning.dark.hex)

    static func color(_ source: Source) -> Color {
        switch source {
        case .all: .primary
        case .battery: battery
        case .adapter: adapter
        }
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
