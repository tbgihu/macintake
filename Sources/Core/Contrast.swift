import Foundation

/// An sRGB colour, 0 to 255 a channel.
public struct RGB: Equatable, Sendable {
    public let hex: UInt32

    public init(_ hex: UInt32) { self.hex = hex }

    var channels: [Double] { [Double(hex >> 16 & 0xff), Double(hex >> 8 & 0xff), Double(hex & 0xff)].map { $0 / 255 } }

    /// WCAG 2's relative luminance.
    public var luminance: Double {
        let linear = channels.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }

    /// WCAG 2's contrast ratio of this colour against `other`, from 1 to 21. Body text needs 4.5 (AA).
    public func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This colour at `alpha` over `background`, as drawn.
    public func over(_ background: RGB, alpha: Double) -> RGB {
        let mixed = zip(channels, background.channels).map { UInt32(($0 * alpha + $1 * (1 - alpha)) * 255 + 0.5) }
        return RGB(mixed[0] << 16 | mixed[1] << 8 | mixed[2])
    }
}

/// The colours of status text and marks: warnings in orange, which the system's own orange is too light for on a
/// light background (2.2:1). Its light and dark values read at 4.5:1 or better on every background of that
/// appearance (`backgrounds`).
public enum StatusText: CaseIterable, Sendable {
    case warning

    public var light: RGB { RGB(0x9C4A00) }
    public var dark: RGB { RGB(0xFF9F0A) }

    /// The darkest light-mode background and the lightest dark-mode one it is drawn on: windows and grouped boxes.
    public static let backgrounds = (light: [RGB(0xFFFFFF), RGB(0xECECEC), RGB(0xE0E0E0)],
                                     dark: [RGB(0x1E1E1E), RGB(0x323232), RGB(0x3C3C3C)])

    /// WCAG AA for body text.
    public static let minimum = 4.5
}

/// The banner that says the recorder isn't running: primary text on the window, tinted with the warning colour.
public enum Banner {
    /// How strongly the warning colour tints it.
    public static let tint = 0.12

    /// Its text, primary as the system draws it (85% black, or 85% white): the banner sets it, so nothing in it is
    /// secondary text, which reads below 4.5:1 on a tint.
    static let text = (light: [RGB(0x000000).over(RGB(0xFFFFFF), alpha: 0.85)],
                       dark: [RGB(0xFFFFFF).over(RGB(0x000000), alpha: 0.85)])

    /// The lowest contrast of its text on it, in each appearance, over every window background.
    public static var lowestContrast: (light: Double, dark: Double) {
        func lowest(_ texts: [RGB], _ backgrounds: [RGB], _ tintColor: RGB) -> Double {
            backgrounds.flatMap { background in
                texts.map { $0.contrast(with: tintColor.over(background, alpha: tint)) }
            }.min() ?? 0
        }
        return (lowest(text.light, StatusText.backgrounds.light, StatusText.warning.light),
                lowest(text.dark, StatusText.backgrounds.dark, StatusText.warning.dark))
    }
}
