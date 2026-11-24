import Foundation

/// The highest power of any second in a stretch, mW: what the Mac used, and that from the battery and from the
/// adapter, each on its own. `0` where none is known.
public struct Peaks: Sendable, Equatable, Codable {
    public var used: Int64 = 0
    public var battery: Int64 = 0
    public var adapter: Int64 = 0

    public init(used: Int64 = 0, battery: Int64 = 0, adapter: Int64 = 0) {
        self.used = used
        self.battery = battery
        self.adapter = adapter
    }

    /// The higher of each.
    public func max(_ other: Peaks) -> Peaks {
        Peaks(used: Swift.max(used, other.used), battery: Swift.max(battery, other.battery),
              adapter: Swift.max(adapter, other.adapter))
    }
}

/// What the SMC's power sensors read over a stretch: energies in mJ, how many once-a-second samples they hold, and
/// the highest second.
public struct Sensed: Sendable, Equatable {
    public var samples: Int64
    /// What the Mac used (`PSTR`).
    public var load: Int64
    /// Out of the battery, and into it (`SBAP`, by sign).
    public var fromBattery: Int64
    public var intoBattery: Int64
    public var peaks: Peaks

    public init(samples: Int64, load: Int64, fromBattery: Int64 = 0, intoBattery: Int64 = 0, peaks: Peaks = Peaks()) {
        self.samples = samples
        self.load = load
        self.fromBattery = fromBattery
        self.intoBattery = intoBattery
        self.peaks = peaks
    }

    /// Scaled by `factor` (`Calibration`), to the millijoule (and milliwatt).
    public func scaled(by factor: Double) -> Sensed {
        func s(_ value: Int64) -> Int64 { Int64((Double(value) * factor).rounded(.toNearestOrAwayFromZero)) }
        return Sensed(samples: samples, load: s(load), fromBattery: s(fromBattery), intoBattery: s(intoBattery),
                      peaks: Peaks(used: s(peaks.used), battery: s(peaks.battery), adapter: s(peaks.adapter)))
    }
}

/// The recorder's once-a-second samples of the SMC's power sensors, kept until the minute they fall in is recorded.
///
/// The power controller keeps exact running sums but publishes them only once a minute, and fails some of its
/// samples, not at random: on a Mac mini under load the seconds it fails are the ones the Mac draws most (above about
/// 80 W there). The SMC reads the same power on its own sensors, a second at a time. So the recorder reads the SMC
/// every second: for each minute's highest second, and to measure a minute the controller didn't fully sample
/// (`Fill.sensor`).
public struct SensorLog: Sendable {
    struct Entry: Sendable {
        var time: Double
        var sample: SMC.Sample
    }

    /// Enough for any stretch between two readings the sensor can stand for.
    static let capacity = 3_600

    private(set) var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }

    public mutating func add(_ sample: SMC.Sample, at time: Double) {
        entries.append(Entry(time: time, sample: sample))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    /// The samples taken after `start` and up to `end` (epoch seconds, as the controller stamps its readings), each
    /// standing for one second. `nil` without any.
    public func sensed(after start: Int64, through end: Int64) -> Sensed? {
        var count: Int64 = 0
        var load = 0.0, out = 0.0, into = 0.0
        var peakUsed = 0.0, peakBattery = 0.0, peakAdapter = 0.0
        for entry in entries where entry.time > Double(start) && entry.time <= Double(end) {
            count += 1
            let used = max(entry.sample.load, 0), battery = min(max(entry.sample.battery, 0), used)
            load += used
            out += max(entry.sample.battery, 0)
            into += max(-entry.sample.battery, 0)
            peakUsed = max(peakUsed, used)
            peakBattery = max(peakBattery, battery)
            peakAdapter = max(peakAdapter, used - battery)
        }
        guard count > 0 else { return nil }
        func mJ(_ ws: Double) -> Int64 { Int64((ws * 1000).rounded(.toNearestOrAwayFromZero)) }
        return Sensed(samples: count, load: mJ(load), fromBattery: mJ(out), intoBattery: mJ(into),
                      peaks: Peaks(used: mJ(peakUsed), battery: mJ(peakBattery), adapter: mJ(peakAdapter)))
    }

    /// Forgets the samples up to `end`, once the stretch they fall in is recorded.
    public mutating func forget(through end: Int64) {
        entries.removeAll { $0.time <= Double(end) }
    }
}

/// How the SMC's sensors read against the power controller: controller ÷ sensor, from the minutes the controller
/// sampled in full. The two are different sensors, about 2 % apart; scaled by this, the sensor reads as the
/// controller would have.
///
/// Each such minute adds what both measured to running sums that fade by `decay` a minute, so the factor follows the
/// last half hour or so and a single minute moves it little. Until a minute has been compared, it is 1.
public struct Calibration: Sendable, Equatable, Codable {
    /// What the controller and the sensor measured over the minutes compared, faded, mJ.
    public var controller: Double = 0
    public var sensor: Double = 0
    /// The adapter's modelled loss and what the adapter delivered, over the minutes the controller sampled any of,
    /// faded alike, mJ: their ratio is the loss of a minute it sampled none of, where the minute itself has no loss
    /// to scale (`lossRatio`).
    public var loss: Double = 0
    public var delivered: Double = 0

    static let decay = 0.95
    /// Further apart than this, the two didn't measure the same thing (a stretch out of step), so it isn't compared.
    static let agreement = 0.9...1.1

    public init() {}

    /// A calibration saved before the loss was learnt reads with none learnt yet.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        controller = try c.decode(Double.self, forKey: .controller)
        sensor = try c.decode(Double.self, forKey: .sensor)
        loss = try c.decodeIfPresent(Double.self, forKey: .loss) ?? 0
        delivered = try c.decodeIfPresent(Double.self, forKey: .delivered) ?? 0
    }

    public var factor: Double { sensor > 0 ? controller / sensor : 1 }

    /// The adapter's loss per millijoule it delivered, as macOS models it, over the recent minutes; `nil` until one
    /// was learnt.
    public var lossRatio: Double? { delivered > 0 ? loss / delivered : nil }

    /// Learns the adapter's loss from the stretch from `a` to `b`, if the controller sampled some of it and modelled
    /// a loss for what the adapter delivered. The seconds it didn't sample hold no loss, so only the sampled seconds'
    /// loss and delivery are compared: both are sums of the same samples.
    public mutating func learnLoss(from a: Reading, to b: Reading) {
        guard let before = a.loss, let after = b.loss,
              let loss = Interval.delta(before, after, range: 0...Interval.maxLoss), loss.count > 0,
              let input = Interval.delta(a.input, b.input, range: 0...Interval.maxLoad), input.sum > 0 else { return }
        let modelled = Double(loss.sum) * 3.6                           // µWh → mJ
        guard modelled < Double(input.sum) else { return }               // more lost than delivered: out of step
        self.loss = self.loss * Self.decay + modelled
        delivered = delivered * Self.decay + Double(input.sum)
    }

    /// Compares the stretch from `a` to `b` with what the sensor read over it, if the controller sampled every second
    /// of it, the Mac was awake throughout, and the sensor read most of it.
    public mutating func compare(from a: Reading, to b: Reading, sensed: Sensed?) {
        guard let sensed, let energy = Energy(from: a, to: b), energy.samples == energy.seconds, energy.seconds > 0,
              abs(b.time - a.time - energy.seconds) <= Interval.slack(b.time - a.time),
              sensed.samples * 10 >= energy.seconds * 9 else { return }
        let measured = Double(energy.battery + energy.adapter)
        let read = Double(sensed.load) * Double(energy.seconds) / Double(sensed.samples)
        guard measured >= 1_000 * Double(energy.seconds), read > 0,
              Self.agreement.contains(measured / read) else { return }
        controller = controller * Self.decay + measured
        sensor = sensor * Self.decay + read
    }
}
