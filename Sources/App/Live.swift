import AppKit
import Observation

/// The live figure: the mean power over the last second, minute or hour, updated every second while the window is
/// visible.
///
/// Each second adds one sample from the SMC. A minute's mean is the last 60 samples; until that many have come in
/// (the window just opened), the rest of the minute is the recorder's last measured minute, so it is always a full
/// minute. An hour's mean is the recorder's measured minutes of the last hour plus the samples since the last one
/// it wrote, over the time the Mac was awake. Hidden or minimised, it stops sampling.
///
/// The SMC's sensors read about 2 % apart from the power controller's counters, which are what gets recorded. So
/// each minute the recorder writes that the controller sampled in full, the SMC's mean over that same minute is
/// compared with it, and the samples are scaled by the ratio: the live figure then agrees with the charts. A minute
/// the controller didn't fully sample is no measure of the sensor: filled at its mean it reads low, and measured by
/// the sensor it is the sensor. Until the window has compared a minute of its own, what the Mac uses is scaled as
/// the recorder scales the sensor (`Calibration`), so under sustained load too it agrees with what is recorded.
@MainActor
@Observable
final class Live {
    enum Window: String, CaseIterable, Identifiable {
        case second, minute, hour

        var id: Self { self }

        var title: String {
            switch self {
            case .second: "1 second mean"
            case .minute: "1 minute mean"
            case .hour: "1 hour mean"
            }
        }
    }

    /// Mean power, W.
    struct Power: Equatable {
        var load = 0.0
        var battery = 0.0
        var charging = 0.0
        var input = 0.0
        /// macOS's estimate of the adapter's draw from the outlet, from the conversion loss it modelled. `nil`
        /// without one.
        var wall: Double?
        /// For an hour: how much of it the Mac was asleep or off, seconds.
        var unmeasured: Int64 = 0

        /// The battery's net flow over the window: out of it into the Mac, or into it from the adapter. Within a
        /// minute or an hour it can do both (the Mac draws more than the adapter supplies in bursts and the battery
        /// refills in between); live, only the balance is shown.
        var fromBattery: Double { max(battery - charging, 0) }
        var intoBattery: Double { max(charging - battery, 0) }
        /// What the Mac uses from the adapter, the rest of its use.
        var fromAdapter: Double { max(load - fromBattery, 0) }

        func value(_ source: Source) -> Double {
            switch source {
            case .all: load
            case .battery: fromBattery
            case .adapter: fromAdapter
            }
        }
    }

    var window: Window = Window(rawValue: UserDefaults.standard.string(forKey: "window") ?? "") ?? .minute {
        didSet {
            UserDefaults.standard.set(window.rawValue, forKey: "window")
            update()
        }
    }

    private(set) var power: Power?

    /// The recorder's rows of the last hour (`Model`): the newest measured one fills the minute and calibrates
    /// the SMC, all of them make the hour.
    var rows: [Row] = [] {
        didSet {
            guard rows != oldValue else { return }
            calibrate()
            update()
        }
    }

    private var minute: Row? {
        let now = Int64(Date().timeIntervalSince1970)
        return rows.last { $0.kind == .measured && !$0.spread && $0.seconds > 0 && $0.end >= now - 180 }
    }

    /// The last minute the controller sampled every second of: the only kind to compare the SMC with.
    private var sampledMinute: Row? {
        guard let minute, minute.samples == minute.seconds else { return nil }
        return minute
    }

    /// Recorded ÷ SMC, for what the Mac used and what went into it.
    private var loadScale = 1.0
    private var inputScale = 1.0
    /// Whether `loadScale` comes from a minute the window compared itself.
    private var comparedLoad = false

    /// The recorder's calibration of the SMC (controller ÷ sensor), which `loadScale` follows until the window has
    /// compared a minute of its own (`Model`).
    var sensorFactor = 1.0 {
        didSet { if !comparedLoad { loadScale = sensorFactor } }
    }
    /// The adapter's modelled loss per unit delivered, from the last minute that had it.
    private var lossRatio: Double?

    private let smc = SMC()
    private var samples: [(time: TimeInterval, sample: SMC.Sample)] = []
    private var timer: Timer?

    init() {
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.visibilityChanged() }
        }
    }

    func start() {
        guard timer == nil, smc != nil else { return update() }
        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        samples.removeAll()
    }

    private func visibilityChanged() {
        if NSApp.occlusionState.contains(.visible) { start() } else { stop() }
    }

    private func tick() {
        let now = Date().timeIntervalSince1970
        if let sample = smc?.sample() { samples.append((now, sample)) }
        // Kept until the recorder has written the minute they fall in: an hour's mean needs those since its last row.
        let recorded = TimeInterval(rows.last { $0.kind == .measured }?.end ?? 0)
        samples.removeAll { now - $0.time >= 180 && $0.time <= recorded }
        if samples.count > 4_000 { samples.removeFirst(samples.count - 4_000) }
        update()
    }

    /// Compares the SMC with the recorder over the minute it just wrote, if the controller sampled all of it and the
    /// window most of it.
    private func calibrate() {
        if let minute, let loss = minute.loss, minute.adapter + minute.charge > 0 {
            lossRatio = Double(loss) / Double(minute.adapter + minute.charge)
        }
        guard let minute = sampledMinute else { return }
        let delivered = minute.adapter + minute.charge
        let within = samples.filter { $0.time > TimeInterval(minute.start) && $0.time <= TimeInterval(minute.end) }
        guard Double(within.count) >= Double(minute.seconds) * 0.75 else { return }
        let seconds = Double(minute.seconds) * 1000
        func ratio(_ recorded: Double, _ sensed: Double) -> Double? {
            guard recorded > 1, sensed > 1 else { return nil }
            let r = recorded / sensed
            return (0.9...1.1).contains(r) ? r : nil                    // further apart: not the same thing
        }
        let count = Double(within.count)
        if let r = ratio(Double(minute.used) / seconds, within.reduce(0) { $0 + $1.sample.load } / count) {
            loadScale = r
            comparedLoad = true
        }
        if let r = ratio(Double(delivered) / seconds, within.reduce(0) { $0 + $1.sample.input } / count) { inputScale = r }
    }

    /// Adds one calibrated SMC sample, as watt-seconds.
    private func add(_ sample: SMC.Sample, to sum: inout Power) {
        sum.load += sample.load * loadScale
        sum.input += sample.input * inputScale
        if sample.battery > 0 { sum.battery += sample.battery * loadScale } else { sum.charging -= sample.battery * inputScale }
    }

    private func update() {
        let now = Date().timeIntervalSince1970
        var sum = Power()
        var seconds = 0.0
        switch window {
        case .second:
            guard let last = samples.last, now - last.time < 3 else { return fallback() }
            add(last.sample, to: &sum)
            seconds = 1
        case .minute:
            let recent = samples.filter { now - $0.time < 60 }.suffix(60)
            for (_, sample) in recent { add(sample, to: &sum) }
            seconds = Double(recent.count)
            if let minute, seconds < 60 {
                let rest = 60 - seconds, length = Double(minute.seconds) * 1000
                sum.load += Double(minute.used) / length * rest
                sum.battery += Double(minute.battery) / length * rest
                sum.charging += Double(minute.charge) / length * rest
                sum.input += Double(minute.adapter + minute.charge) / length * rest
                seconds = 60
            }
        case .hour:
            let start = Int64(now) - 3600
            var recordedEnd = start
            for row in rows where row.kind == .measured && row.end > start && row.seconds > 0 {
                // A row straddling the hour's start counts for the part inside it.
                let share = row.start >= start ? 1 : Double(row.end - start) / Double(row.end - row.start)
                sum.load += Double(row.used) / 1000 * share
                sum.battery += Double(row.battery) / 1000 * share
                sum.charging += Double(row.charge) / 1000 * share
                sum.input += Double(row.adapter + row.charge) / 1000 * share
                seconds += Double(row.seconds) * share
                recordedEnd = max(recordedEnd, row.end)
            }
            for (time, sample) in samples where time > TimeInterval(recordedEnd) {
                add(sample, to: &sum)
                seconds += 1
            }
            sum.unmeasured = max(0, 3600 - Int64(seconds.rounded()))
        }
        guard seconds > 0 else { return fallback() }
        var mean = Power(load: sum.load / seconds, battery: sum.battery / seconds, charging: sum.charging / seconds,
                         input: sum.input / seconds, unmeasured: sum.unmeasured)
        mean.wall = lossRatio.map { mean.input * (1 + $0) }
        power = mean
    }

    /// Without SMC samples (none yet, or a Mac without the sensors): the recorder's last minute.
    private func fallback() {
        guard window != .hour, let minute else { power = nil; return }
        let length = Double(minute.seconds) * 1000
        var mean = Power()
        mean.load = Double(minute.used) / length
        mean.battery = Double(minute.battery) / length
        mean.charging = Double(minute.charge) / length
        mean.input = Double(minute.adapter + minute.charge) / length
        mean.wall = lossRatio.map { mean.input * (1 + $0) }
        power = mean
    }
}
