import Foundation

/// Fifteen minutes of recorded time: the unit the database rolls rows up into, so any range reads at most a few
/// tens of thousands of these. Fifteen minutes divide every time zone's offset, so local hours and days are always
/// whole quarters.
public struct Quarter: Sendable, Equatable {
    public static let length: Int64 = 900

    /// Start, epoch seconds / 900.
    public var index: Int64
    /// Measured energy, mJ (see `Row`).
    public var battery: Int64 = 0
    public var adapter: Int64 = 0
    public var charge: Int64 = 0
    /// Adapter loss over the measured time that has it, mJ, and how much of that time has it, seconds.
    public var loss: Int64 = 0
    public var lossSeconds: Int64 = 0
    /// Estimated energy from the battery while asleep, mJ.
    public var estimated: Int64 = 0
    /// Seconds counted, and seconds not counted.
    public var measuredSeconds: Int64 = 0
    public var gapSeconds: Int64 = 0
    /// Part of its energy came from a stretch whose timing is known only as a whole (`Row.spread`).
    public var spread: Bool = false
    /// The highest second in it, mW (`Row.peak`): what the Mac used, and that from the battery and from the adapter,
    /// each on its own.
    public var peak: Int64 = 0
    public var peakBattery: Int64 = 0
    public var peakAdapter: Int64 = 0

    public init(index: Int64) {
        self.index = index
    }

    public var start: Int64 { index * Self.length }

    public mutating func add(_ other: Quarter) {
        battery += other.battery
        adapter += other.adapter
        charge += other.charge
        loss += other.loss
        lossSeconds += other.lossSeconds
        estimated += other.estimated
        measuredSeconds += other.measuredSeconds
        gapSeconds += other.gapSeconds
        spread = spread || other.spread
        peak = max(peak, other.peak)
        peakBattery = max(peakBattery, other.peakBattery)
        peakAdapter = max(peakAdapter, other.peakAdapter)
    }

    /// `rows` rolled up into quarters, each row shared out by how much of it falls in each (by time, to the
    /// millijoule; the last quarter a row touches takes what rounding leaves, so totals stay exact).
    public static func rollUp(_ rows: [Row]) -> [Quarter] {
        var quarters: [Int64: Quarter] = [:]
        for row in rows where row.end > row.start {
            let duration = row.end - row.start
            var index = row.start / length
            let last = (row.end - 1) / length
            var given = Quarter(index: 0)
            while index <= last {
                let overlap = min(row.end, (index + 1) * length) - max(row.start, index * length)
                func share(_ value: Int64, _ taken: Int64) -> Int64 {
                    index == last ? value - taken : value * overlap / duration
                }
                var part = Quarter(index: index)
                part.spread = row.spread
                switch row.kind {
                case .measured:
                    part.battery = share(row.battery, given.battery)
                    part.adapter = share(row.adapter, given.adapter)
                    part.charge = share(row.charge, given.charge)
                    part.measuredSeconds = share(row.seconds, given.measuredSeconds)
                    if let loss = row.loss {
                        part.loss = share(loss, given.loss)
                        part.lossSeconds = share(row.seconds, given.lossSeconds)
                    }
                    part.peak = row.peak                            // in every quarter the row touches
                    part.peakBattery = row.peakBattery
                    part.peakAdapter = row.peakAdapter
                case .estimated:
                    part.estimated = share(row.battery, given.estimated)
                case .gap:
                    part.gapSeconds = share(row.seconds, given.gapSeconds)
                }
                given.add(part)
                quarters[index, default: Quarter(index: index)].add(part)
                index += 1
            }
        }
        return quarters.values.sorted { $0.index < $1.index }
    }
}
