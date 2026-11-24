import Foundation

/// What a stretch of time holds.
public enum Kind: Int, Sendable, Codable {
    /// Counted by the power controller, sample by sample.
    case measured = 0
    /// Not counted, but what the battery gave meanwhile is known from its charge (asleep on battery).
    case estimated = 1
    /// Not counted, and unknown.
    case gap = 2
}

/// Why time was not counted.
public enum Reason: Int, Sendable, Codable {
    case none = 0
    /// The Mac slept: the controller doesn't count then.
    case sleep = 1
    /// The Mac was shut down or restarted.
    case restart = 2
    /// The counters made no sense for this stretch (a firmware reset), so it is left out.
    case unreadable = 3
    /// The Mac was awake, but the controller failed every sample of the stretch and nothing else measured it.
    case unsampled = 4
}

/// How a measured row's seconds that the controller failed to sample were filled in.
///
/// The controller fails some of its once-a-second samples (`Reading.errors`): such a second is counted, but adds
/// nothing to any sum. Taken as they are, the sums would make those seconds 0 W.
public enum Fill: Int, Sendable, Codable {
    /// Nothing filled: every second was sampled, or it isn't known how many were (`Row.samples` is `nil`).
    case none = 0
    /// At the mean of the seconds sampled in the same stretch. The controller fails mostly in the seconds the Mac
    /// draws most, so under load this reads low; it is what remains when nothing else measured the stretch.
    case mean = 1
    /// From the SMC's power sensors, which the recorder samples once a second, calibrated against the controller
    /// (`SensorLog`, `Calibration`). Each energy is the larger of what the sensor read over the whole stretch and
    /// what the controller counted in the seconds it sampled.
    case sensor = 2
}

/// A stretch of time and the energy in it, in millijoules. What gets recorded.
///
/// - `battery`: energy the Mac used from its battery.
/// - `adapter`: energy the Mac used straight from the power adapter.
/// - `charge`: energy the adapter put into the battery. Not use: it is counted when the battery gives it back.
/// - `loss`: the adapter's conversion loss as macOS models it (wall = adapter + charge + loss). `nil` if unknown.
///
/// `seconds` is how much of `start` to `end` the row stands for: a measured row whose timing within a longer stretch is
/// unknown (`spread`) covers only its awake seconds of it, the rest being a gap row over the same stretch.
///
/// `samples` is how many of a measured row's `seconds` the controller sampled; `fill` says how the rest were filled
/// in. `nil` on firmware that doesn't count the samples it fails.
///
/// `peak`, `peakBattery` and `peakAdapter` are a measured row's highest second, mW: as the SMC read it, or the row's
/// mean where it read nothing; never below the mean. `0` for a row spread over a stretch, whose timing isn't known.
public struct Row: Sendable, Equatable, Codable {
    public var start: Int64
    public var end: Int64
    public var kind: Kind
    public var reason: Reason
    public var battery: Int64
    public var adapter: Int64
    public var charge: Int64
    public var loss: Int64?
    public var seconds: Int64
    public var spread: Bool
    public var samples: Int64?
    public var fill: Fill
    public var peak: Int64
    public var peakBattery: Int64
    public var peakAdapter: Int64

    public init(start: Int64, end: Int64, kind: Kind, reason: Reason = .none, battery: Int64 = 0, adapter: Int64 = 0,
                charge: Int64 = 0, loss: Int64? = nil, seconds: Int64? = nil, spread: Bool = false,
                samples: Int64? = nil, fill: Fill = .none, peak: Int64 = 0, peakBattery: Int64 = 0,
                peakAdapter: Int64 = 0) {
        self.start = start
        self.end = end
        self.kind = kind
        self.reason = reason
        self.battery = battery
        self.adapter = adapter
        self.charge = charge
        self.loss = loss
        self.seconds = seconds ?? (end - start)
        self.spread = spread
        self.samples = samples
        self.fill = fill
        self.peak = peak
        self.peakBattery = peakBattery
        self.peakAdapter = peakAdapter
    }

    /// What the Mac used.
    public var used: Int64 { battery + adapter }
}

/// A time the Mac slept, epoch seconds, as the recorder saw it (system power notifications) or the kernel reports
/// it (`kern.sleeptime`, `kern.waketime`).
public struct Span: Sendable, Equatable, Codable {
    public var start: Int64
    public var end: Int64

    public init(start: Int64, end: Int64) {
        self.start = start
        self.end = end
    }
}

/// Turns two readings into rows.
///
/// The energy of the seconds the controller sampled is exact: each accumulator's delta is the sum of its 1 s samples.
/// The load, battery and loss sums are clean, but the controller adds whole multiples of 2³² to a sum across some
/// sleeps (a firmware wrap bug); `delta` removes them using the sample count, which bounds what a sum can have grown
/// by.
///
/// The load counter's count is the time it counted, sampled or not. When it falls short of the time between the
/// readings, the Mac slept (or restarted) in between, and the controller didn't count then. The sleeps the recorder
/// or the kernel saw place that time; without them the awake energy is spread over the stretch (`spread`).
///
/// Of the seconds counted, the controller fails to sample some (`Reading.errors`), mostly in the seconds the Mac
/// draws most. Their energy is filled in: from the SMC's sensors where the recorder sampled them over the stretch,
/// else at the mean of the seconds sampled (`Fill`). A stretch with no sample and no sensor reading is a gap
/// (`unsampled`).
public enum Interval {
    /// The sums jump by whole multiples of this across a firmware wrap.
    static let step: Int64 = 1 << 32
    /// Most a Mac draws, mW per sample (a Mac Studio's supply is rated 480 W).
    static let maxLoad: Int64 = 600_000
    /// Most a battery gives or takes, mW per sample.
    static let maxBattery: Int64 = 300_000
    /// Most adapter loss, µWh per sample (≈ 216 W).
    static let maxLoss: Int64 = 60_000
    /// A restart moved the boot time by more than this, seconds (the kernel re-derives it when the clock is set).
    static let bootSlack: Int64 = 120
    /// Below this, a sleep's battery estimate is under the gauge's resolution (1 mAh), seconds.
    static let minimumEstimate: Int64 = 15 * 60
    /// An estimate implying more than this average power asleep is a gauge correction, not use, mW.
    static let maxSleepPower: Int64 = 5_000

    /// A measured row longer than a couple of readings (the recorder wasn't running) is `spread`: its energy is exact
    /// but its timing within the stretch isn't known, seconds.
    static let longest: Int64 = 150

    /// Uncounted time below this is the controller's sampling jitter, not a sleep (it reports 59 to 61 samples a
    /// minute).
    static func slack(_ seconds: Int64) -> Int64 { max(5, seconds / 50) }

    /// The delta of a sum between two readings whose per-sample values lie in `range`, with any whole wraps of
    /// `step` removed. `samples` is how many samples went into the sum, when that is fewer than the count's change
    /// (the load's count includes the seconds that failed, which add nothing): the sum is bounded by those alone.
    /// `nil` if no number of wraps brings it into range, or the count went backwards.
    public static func delta(_ a: Accumulator, _ b: Accumulator, range: ClosedRange<Int64>,
                             samples: Int64? = nil) -> (sum: Int64, count: Int64)? {
        let count = b.count &- a.count
        guard count >= 0, count < Int64(Int32.max) else { return nil }
        let n = samples ?? count
        guard n >= 0, n <= count else { return nil }
        let low = range.lowerBound * n, high = range.upperBound * n
        let raw = b.sum &- a.sum
        if raw >= low && raw <= high { return (raw, count) }
        let middle = low / 2 + high / 2
        let wraps = (raw &- middle) / step
        for k in [wraps - 1, wraps, wraps + 1] {
            let sum = raw &- k &* step
            if sum >= low && sum <= high { return (sum, count) }
        }
        return nil
    }

    /// The rows between readings `a` and `b`. `sleeps` are the sleeps known around them, in any order; `sensed` is
    /// what the SMC's sensors read from `a` to `b`, calibrated, if the recorder sampled them.
    public static func rows(from a: Reading, to b: Reading, sleeps: [Span] = [], sensed: Sensed? = nil,
                            lossRatio: Double? = nil) -> [Row] {
        let length = b.time - a.time
        guard length > 0 else { return [] }

        if abs(b.boot - a.boot) > bootSlack || b.load.count < a.load.count {
            return restart(from: a, to: b, sensed: sensed, lossRatio: lossRatio)
        }
        guard let energy = Energy(from: a, to: b, sensed: sensed, lossRatio: lossRatio) else {
            return [Row(start: a.time, end: b.time, kind: .gap, reason: .unreadable)]
        }
        let uncounted = length - energy.seconds
        if uncounted <= slack(length) {
            return [energy.row(a.time, b.time)]                         // awake throughout
        }
        let spans = merged(sleeps, within: a.time, b.time)
        let asleep = spans.reduce(0) { $0 + $1.end - $1.start }
        var rows: [Row]
        if !spans.isEmpty, abs(asleep - uncounted) <= slack(length) + 60 {
            // The sleeps explain the uncounted time: the awake stretches around them hold the energy, split by
            // length (they are each at most a minute or so long, so this places it to the minute).
            var awake: [Span] = []
            var cursor = a.time
            for span in spans {
                if span.start > cursor { awake.append(Span(start: cursor, end: span.start)) }
                cursor = span.end
            }
            if cursor < b.time { awake.append(Span(start: cursor, end: b.time)) }
            rows = energy.split(over: awake)
            rows += spans.map { Row(start: $0.start, end: $0.end, kind: .gap, reason: .sleep) }
        } else {
            rows = [energy.row(a.time, b.time, seconds: energy.seconds, spread: true),
                    Row(start: a.time, end: b.time, kind: .gap, reason: .sleep, seconds: uncounted, spread: true)]
        }
        rows += estimate(from: a, to: b, measured: energy, gaps: rows.filter { $0.kind == .gap })
        return rows.sorted { ($0.start, $0.kind.rawValue) < ($1.start, $1.kind.rawValue) }
    }

    /// Across a restart the sums start again at the boot. What the Mac used since is still exact if the sums are
    /// plausible from zero; the time from `a` until the boot (the shutdown) is a gap.
    static func restart(from a: Reading, to b: Reading, sensed: Sensed? = nil, lossRatio: Double? = nil) -> [Row] {
        let zero = Reading(time: b.boot, boot: b.boot, input: .init(sum: 0, count: 0), load: .init(sum: 0, count: 0),
                           charge: .init(sum: 0, count: 0), discharge: .init(sum: 0, count: 0),
                           loss: b.loss.map { _ in .init(sum: 0, count: 0) }, external: b.external, battery: nil,
                           errors: b.errors.map { _ in 0 })
        var rows: [Row] = []
        let boot = min(max(b.boot, a.time), b.time)
        var measured: Energy?
        if b.boot > a.time, b.boot < b.time, let energy = Energy(from: zero, to: b, sensed: sensed, lossRatio: lossRatio),
           energy.seconds <= b.time - b.boot + slack(b.time - b.boot) {
            measured = energy
            let uncounted = b.time - b.boot - energy.seconds
            if uncounted <= slack(b.time - b.boot) {
                rows.append(energy.row(b.boot, b.time))
            } else {
                rows.append(energy.row(b.boot, b.time, seconds: energy.seconds, spread: true))
                rows.append(Row(start: b.boot, end: b.time, kind: .gap, reason: .restart, seconds: uncounted, spread: true))
            }
            rows.append(Row(start: a.time, end: boot, kind: .gap, reason: .restart))
        } else {
            rows.append(Row(start: a.time, end: b.time, kind: .gap, reason: .restart))
        }
        rows = rows.filter { $0.end > $0.start }
        rows += estimate(from: a, to: b, measured: measured, gaps: rows.filter { $0.kind == .gap })
        return rows.sorted { ($0.start, $0.kind.rawValue) < ($1.start, $1.kind.rawValue) }
    }

    /// What the battery gave while the controller didn't count, from its charge before and after: only when the Mac ran on
    /// battery at both readings (so the adapter can't have refilled it unseen) and the gap is long enough for the
    /// gauge to resolve. Spread over the gaps by their length.
    static func estimate(from a: Reading, to b: Reading, measured: Energy?, gaps: [Row]) -> [Row] {
        guard !a.external, !b.external, let before = a.battery, let after = b.battery else { return [] }
        let seconds = gaps.reduce(0) { $0 + $1.seconds }
        guard seconds >= minimumEstimate else { return [] }
        // mAh × mV = µWh; × 3.6 = mJ.
        let given = (before.charge - after.charge) * (before.voltage + after.voltage) / 2 * 36 / 10
        let counted = (measured?.battery ?? 0) - (measured?.charge ?? 0)
        let uncounted = given - counted
        guard uncounted >= 0, uncounted <= maxSleepPower * seconds else { return [] }
        var rows: [Row] = []
        var left = uncounted
        for (index, gap) in gaps.enumerated() {
            let share = index == gaps.count - 1 ? left : uncounted * gap.seconds / seconds
            left -= share
            rows.append(Row(start: gap.start, end: gap.end, kind: .estimated, reason: gap.reason, battery: share,
                            seconds: gap.seconds, spread: gap.spread))
        }
        return rows
    }

    /// `spans` clipped to `start` to `end`, sorted, overlaps joined.
    static func merged(_ spans: [Span], within start: Int64, _ end: Int64) -> [Span] {
        var result: [Span] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            let s = max(span.start, start), e = min(span.end, end)
            guard e > s else { continue }
            if let last = result.last, s <= last.end {
                result[result.count - 1].end = max(last.end, e)
            } else {
                result.append(Span(start: s, end: e))
            }
        }
        return result
    }
}

/// The energy between two readings, mJ, and how many seconds the controller counted.
struct Energy: Equatable {
    var battery: Int64
    var adapter: Int64
    var charge: Int64
    var loss: Int64?
    var seconds: Int64
    /// Of `seconds`, how many the controller sampled, `nil` if unknown.
    var samples: Int64?
    var fill: Fill = .none
    /// The highest second the SMC read, calibrated, if it read the stretch.
    var peaks: Peaks?

    /// `lossRatio` is the adapter's recent loss per millijoule delivered (`Calibration.lossRatio`), for a stretch
    /// the sensor measured but the controller sampled none of, which has no loss of its own to scale.
    init?(from a: Reading, to b: Reading, sensed: Sensed? = nil, lossRatio: Double? = nil) {
        let ticks = b.load.count &- a.load.count
        // The seconds the controller failed to sample: counted, but in no sum. Trusted only when consistent: no
        // more than were counted, and the load no more than the samples left can hold. Otherwise unknown, as on
        // firmware without the count, and the sums are taken as they are.
        var failed: Int64?
        if let before = a.errors, let after = b.errors, after &- before >= 0, after &- before <= ticks {
            failed = after &- before
        }
        var load = failed.flatMap { Interval.delta(a.load, b.load, range: 0...Interval.maxLoad, samples: ticks - $0) }
        if load == nil {
            failed = nil
            load = Interval.delta(a.load, b.load, range: 0...Interval.maxLoad)
        }
        guard let load,
              let discharge = Interval.delta(a.discharge, b.discharge, range: -Interval.maxBattery...0),
              let charge = Interval.delta(a.charge, b.charge, range: 0...Interval.maxBattery) else { return nil }
        let counted = load.count, sampled = failed.map { counted - $0 }
        seconds = counted
        samples = sampled
        var used = load.sum, out = -discharge.sum, into = charge.sum
        var loss: Int64?
        if let before = a.loss, let after = b.loss,
           let delta = Interval.delta(before, after, range: 0...Interval.maxLoss) {
            loss = delta.sum * 36 / 10                                  // µWh → mJ
        }

        // Without a single input sample the Mac ran on battery throughout: everything it used came from there.
        let input = b.input.count &- a.input.count
        func split(_ used: Int64, _ out: Int64, onBattery: Bool) -> (battery: Int64, adapter: Int64) {
            let battery = onBattery ? used : min(out, used)
            return (battery, used - battery)
        }

        if let sampled, sampled < counted, let sensed, sensed.samples > 0,
           sensed.samples * 2 >= counted, sensed.samples <= counted + Interval.slack(counted) {
            // Seconds failed, and the sensor read the stretch: it measures what the controller missed. What it read
            // over its samples, as a mean over the seconds counted; never less than the controller counted itself.
            // The adapter's modelled loss grows with what the adapter delivered.
            fill = .sensor
            func whole(_ value: Int64) -> Int64 { scaled(value, counted, sensed.samples) }
            // The input count is no guide to the source when samples failed: a Mac on the adapter is.
            let onBattery = input == 0 && !a.external && !b.external
            let before = split(used, out, onBattery: input == 0)
            used = max(used, whole(sensed.load))
            out = max(out, whole(sensed.fromBattery))
            into = max(into, whole(sensed.intoBattery))
            let after = split(used, out, onBattery: onBattery)
            (battery, adapter) = after
            let delivered = before.adapter + charge.sum, now = after.adapter + into
            if delivered > 0 {
                loss = loss.map { scaled($0, now, delivered) }
            } else if now > 0, a.loss != nil, b.loss != nil, let lossRatio {
                loss = Int64((Double(now) * lossRatio).rounded(.toNearestOrAwayFromZero))
            } else {
                loss = now > 0 ? nil : loss
            }
        } else {
            // Seconds that failed take the mean of those sampled in the same stretch, every sum alike, so the balance
            // between them holds. With no sample at all, nothing is known (`isUnsampled`).
            if let sampled, sampled > 0, sampled < counted {
                fill = .mean
                used = scaled(used, counted, sampled)
                out = scaled(out, counted, sampled)
                into = scaled(into, counted, sampled)
                loss = loss.map { scaled($0, counted, sampled) }
            }
            (battery, adapter) = split(used, out, onBattery: input == 0)
        }
        self.charge = into
        self.loss = loss
        peaks = sensed?.peaks
    }

    init(battery: Int64, adapter: Int64, charge: Int64, loss: Int64?, seconds: Int64, samples: Int64? = nil,
         fill: Fill = .none, peaks: Peaks? = nil) {
        self.battery = battery
        self.adapter = adapter
        self.charge = charge
        self.loss = loss
        self.seconds = seconds
        self.samples = samples
        self.fill = fill
        self.peaks = peaks
    }

    /// Awake, but not one second sampled and no sensor reading: what the Mac used is unknown, not 0.
    var isUnsampled: Bool { samples == 0 && seconds > 0 && fill != .sensor }

    /// The row for `start` to `end` (standing for `seconds` of it, all of it by default): measured, or a gap if
    /// nothing was sampled. Its samples are the same share of its seconds as here. A stretch longer than
    /// `Interval.longest` is always `spread`.
    func row(_ start: Int64, _ end: Int64, seconds: Int64? = nil, spread: Bool = false) -> Row {
        let spread = spread || end - start > Interval.longest
        if isUnsampled {
            return Row(start: start, end: end, kind: .gap, reason: .unsampled, seconds: seconds, spread: spread)
        }
        let length = seconds ?? (end - start)
        let share = samples.map { self.seconds > 0 ? min(scaled($0, length, self.seconds), length) : length }
        // The highest second, never below the row's mean; none for a row whose timing isn't known.
        var top = Peaks()
        if !spread, length > 0 {
            top = Peaks(used: (battery + adapter) / length, battery: battery / length, adapter: adapter / length)
            if let peaks { top = top.max(peaks) }
        }
        return Row(start: start, end: end, kind: .measured, battery: battery, adapter: adapter, charge: charge,
                   loss: loss, seconds: length, spread: spread, samples: share, fill: fill, peak: top.used,
                   peakBattery: top.battery, peakAdapter: top.adapter)
    }

    /// Rows over `spans`, the energy split by their lengths; the last takes what rounding leaves.
    func split(over spans: [Span]) -> [Row] {
        let total = spans.reduce(0) { $0 + $1.end - $1.start }
        guard total > 0 else { return [] }
        var left = self
        // Split across sleeps, the SMC's highest second fell in one of the spans, which isn't known: each span
        // keeps its own mean.
        if spans.count > 1 { left.peaks = nil }
        var rows: [Row] = []
        for (index, span) in spans.enumerated() {
            let length = span.end - span.start
            if index == spans.count - 1 {
                rows.append(left.row(span.start, span.end))
                break
            }
            func part(_ value: Int64) -> Int64 { value * length / total }
            let piece = Energy(battery: part(battery), adapter: part(adapter), charge: part(charge),
                               loss: loss.map(part), seconds: seconds, samples: samples, fill: fill)
            rows.append(piece.row(span.start, span.end))
            left.battery -= piece.battery
            left.adapter -= piece.adapter
            left.charge -= piece.charge
            left.loss = left.loss.map { $0 - (piece.loss ?? 0) }
        }
        return rows
    }
}

/// `value × numerator / denominator`, rounded half away from zero, without overflowing in between. `denominator`
/// must be positive and the result fit in 64 bits.
func scaled(_ value: Int64, _ numerator: Int64, _ denominator: Int64) -> Int64 {
    let (quotient, remainder) = denominator.dividingFullWidth(value.multipliedFullWidth(by: numerator))
    guard remainder.magnitude * 2 >= denominator.magnitude else { return quotient }
    return (value < 0) != (numerator < 0) ? quotient - 1 : quotient + 1
}
