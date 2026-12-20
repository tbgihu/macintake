import Foundation

/// Things that take about as much energy as a total, for a feel of its size: each one shown only where it reads
/// well, so they change as the total grows. What each takes is a typical figure, not a measurement.
public struct Comparison: Sendable, Equatable {
    public enum Kind: Sendable { case count, times }

    /// What one of them takes, mJ.
    public let unit: Int64
    /// `count`: the phrase with `#` for the number, "boiling # litres of water". `times`: a feat, said once, twice
    /// or so many times, "climbing Mount Everest".
    public let phrase: String
    public let kind: Kind
    /// How many of them it must come to, to be shown.
    public let range: Range<Double>

    init(_ wh: Double, _ phrase: String, _ kind: Kind = .count, _ range: Range<Double>? = nil) {
        unit = Int64((wh * 3_600_000).rounded())
        self.phrase = phrase
        self.kind = kind
        self.range = range ?? (kind == .count ? 2..<10_000 : 1..<1_000)
    }

    // What a body of 70 kg burns to climb a metre: 17.33 J a kg for each metre walked up a gradient of 0.45, the
    // steepest the study measured (Minetti et al., J Appl Physiol, 2002), which rises 0.45 / √(1 + 0.45²) m. About
    // 4.3 times the work of lifting the body that metre, since muscles turn about a quarter of what they burn into
    // work.
    private static let metre = 70 * 17.33 * (1 + 0.45 * 0.45).squareRoot() / 0.45 / 3_600
    // Floors of 3 m.
    private static let floor = metre * 3
    // An electric car at 160 Wh a km.
    private static let km = 160.0
    // An American home, 10,500 kWh a year.
    private static let homeHour = 10_500_000 / 8_766.0

    public static let all: [Comparison] = [
        Comparison(floor, "walking up # floors", .count, 2..<92),
        // The Eiffel Tower's top floor, 276 m.
        Comparison(metre * 276, "climbing the Eiffel Tower", .times, 1..<101.1),
        // Base camp to the summit: four days' climbing, to Camps 2, 3 and 4, then the top, at the 20.63 MJ a day
        // climbers above base camp burned, measured with doubly labelled water (Reynolds et al., J Nutr, 1999).
        // Cold, thin air and a load cost far more than the height alone.
        Comparison(4 * 20_630_000 / 3_600, "climbing Mount Everest", .times),
        // A recent iPhone's battery holds 13 to 19 Wh.
        Comparison(15, "# iPhone charges"),
        // A 1,000 W microwave for 3 minutes.
        Comparison(50, "# bags of microwave popcorn"),
        // 105 kcal at 4,184 J a kcal.
        Comparison(105 * 4_184 / 3_600, "# bananas"),
        // A litre from 20 °C to 100 °C at 4,186 J a kg per kelvin.
        Comparison(4_186 * 80 / 3_600, "boiling # litres of water"),
        // 8 minutes at 8 litres a minute, warmed 30 °C.
        Comparison(64 * 4_186 * 30 / 3_600, "# hot showers"),
        // 2,000 kcal.
        Comparison(2_000 * 4_184 / 3_600, "# days of a person’s food"),
        Comparison(km, "driving an electric car # km", .count, 2..<4_506),
        // New York to Los Angeles by road, 4,506 km.
        Comparison(km * 4_506, "driving an electric car across the USA", .times, 1..<8.9),
        // The equator, 40,075 km.
        Comparison(km * 40_075, "driving an electric car around the world", .times),
        Comparison(homeHour, "powering a home for # hours", .count, 2..<48),
        Comparison(homeHour * 24, "powering a home for # days"),
        Comparison(homeHour * 1_000 / 60, "powering a town of 1,000 homes for # minutes"),
        // Petrol's lower heating value, 32 MJ a litre.
        Comparison(32_000_000 / 3_600, "# litres of petrol"),
        // A kilogram of TNT is 4.184 MJ by definition.
        Comparison(4_184_000 / 3_600, "# kg of TNT"),
        // A chairlift's drive, about 250 kW.
        Comparison(250_000, "running a ski lift for # hours"),
        // About a gigajoule.
        Comparison(1_000_000_000 / 3_600, "# lightning strikes"),
        // A jumbo jet (a 747) burns about 10.5 t of kerosene an hour at 43.1 MJ a kg.
        Comparison(10_500 * 43_100_000 / 3_600 / 3_600, "flying a jumbo jet for # seconds"),
        // The Hoover Dam at full power, 2,080 MW.
        Comparison(2_080_000_000 / 3_600, "running the Hoover Dam for # seconds"),
    ]

    /// How many of them `millijoules` is.
    public func count(_ millijoules: Int64) -> Double {
        Double(millijoules) / Double(unit)
    }

    /// As it reads: "boiling 11 litres of water", "climbing Mount Everest twice".
    public func text(_ millijoules: Int64) -> String {
        let n = count(millijoules)
        switch kind {
        case .count:
            return phrase.replacingOccurrences(of: "#", with: n.rounded().formatted(.number.precision(.fractionLength(0))))
        case .times:
            let times = Int(n)
            return times < 2 ? phrase : times == 2 ? "\(phrase) twice" : "\(phrase) \(times.formatted()) times"
        }
    }

    /// One of the comparisons that read well at `millijoules`, or none. Which one, where several do, is decided by
    /// `seed`, so it stays put for as long as the seed does.
    public static func pick(_ millijoules: Int64, seed: UInt64) -> Comparison? {
        var generator = SplitMix(state: seed)
        return all.shuffled(using: &generator).first { $0.range.contains($0.count(millijoules)) }
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
