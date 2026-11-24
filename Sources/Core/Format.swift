import Foundation

/// How energy and power read: three significant figures at most, the unit chosen by size.
public enum Format {
    /// Millijoules as Wh or kWh: "0.42 Wh", "18.3 Wh", "412 Wh", "1.24 kWh".
    public static func energy(_ millijoules: Int64) -> String {
        let wh = Double(millijoules) / 3_600_000
        return wh.magnitude >= 1000 ? "\(figures(wh / 1000)) kWh" : "\(figures(wh)) Wh"
    }

    /// The number and unit apart, for a big number with a small unit.
    public static func energyParts(_ millijoules: Int64) -> (value: String, unit: String) {
        let wh = Double(millijoules) / 3_600_000
        return wh.magnitude >= 1000 ? (figures(wh / 1000), "kWh") : (figures(wh), "Wh")
    }

    /// Milliwatts as W: "0.38 W", "8.21 W", "41.0 W", "132 W".
    public static func power(_ milliwatts: Int64) -> String {
        "\(figures(Double(milliwatts) / 1000)) W"
    }

    public static func powerParts(_ milliwatts: Int64) -> (value: String, unit: String) {
        (figures(Double(milliwatts) / 1000), "W")
    }

    /// Up to three significant figures, in plain notation: 0.0042 → "0.004", 0 → "0".
    public static func figures(_ value: Double) -> String {
        let magnitude = value.magnitude
        guard magnitude >= 0.0005 else { return "0" }
        let decimals = magnitude >= 100 ? 0 : magnitude >= 10 ? 1 : magnitude >= 1 ? 2 : 3
        return value.formatted(.number.precision(.fractionLength(decimals)))
    }

    /// An axis tick: as few digits as it needs, "0.5", "2.5", "100".
    public static func axis(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...3)))
    }

    /// Seconds as "3 h 12 min", "45 min", "under a minute".
    public static func duration(_ seconds: Int64) -> String {
        guard seconds >= 60 else { return seconds > 0 ? "under a minute" : "none" }
        let minutes = seconds / 60, days = minutes / 1440, hours = minutes % 1440 / 60, rest = minutes % 60
        if days > 0 { return hours > 0 ? "\(days) d \(hours) h" : "\(days) d" }
        if hours > 0 { return rest > 0 ? "\(hours) h \(rest) min" : "\(hours) h" }
        return "\(rest) min"
    }
}
