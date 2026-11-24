import Foundation
import IOKit

/// One firmware accumulator: a running sum of power samples and how many samples it holds.
///
/// The power controller samples about once a second and adds each sample to the sum, so between two readings
/// `Δsum / Δsamples` is the mean power and `Δsum × 1 s` the energy of the seconds sampled. The sums of `SystemPowerIn`,
/// `SystemLoad` and the battery are in mW (a sample is 1 s, so mW × 1 s = mJ); the adapter loss is in µWh per second,
/// as the firmware reports it. Only deltas mean anything: the absolute sums are seeded and jump across sleep (see
/// `Interval`).
///
/// The load's count is every second counted, including those the controller failed to sample (`Reading.errors`),
/// which add nothing to any sum.
public struct Accumulator: Sendable, Equatable, Codable {
    public var sum: Int64
    public var count: Int64

    public init(sum: Int64, count: Int64) {
        self.sum = sum
        self.count = count
    }
}

/// The battery as the gauge reports it, for estimating what it gave while the Mac slept.
public struct BatteryState: Sendable, Equatable, Codable {
    /// Remaining charge, mAh (`AppleRawCurrentCapacity`, the gauge's own value, not the rounded percentage).
    public var charge: Int64
    /// Terminal voltage, mV.
    public var voltage: Int64

    public init(charge: Int64, voltage: Int64) {
        self.charge = charge
        self.voltage = voltage
    }
}

/// One reading of `AppleSmartBattery`'s `PowerTelemetryData`. The gauge publishes a new one about every 60 s, stamped
/// with `UpdateTime`; reading more often returns the same values.
public struct Reading: Sendable, Equatable, Codable {
    /// When the gauge published these values, epoch seconds.
    public var time: Int64
    /// When the Mac booted, epoch seconds. The accumulators restart at boot.
    public var boot: Int64
    /// Power into the Mac at its power port (USB-C or MagSafe, or the internal supply's output on a desktop).
    public var input: Accumulator
    /// What the Mac itself used, whatever it came from.
    public var load: Accumulator
    /// Power into the battery (samples while it charged), mW.
    public var charge: Accumulator
    /// Power out of the battery (samples while it discharged, negative), mW.
    public var discharge: Accumulator
    /// The adapter's conversion loss as macOS models it, µWh per sample. `nil` where the firmware has none.
    public var loss: Accumulator?
    /// Whether a power adapter is connected.
    public var external: Bool
    /// The battery, `nil` on a Mac without one.
    public var battery: BatteryState?
    /// How many of its once-a-second samples the controller failed to take since the boot
    /// (`PowerTelemetryErrorCount`). `nil` where the firmware doesn't report it.
    ///
    /// A failed second still counts in `load.count` but adds nothing to any sum, so the load's samples are
    /// `load.count − errors`. The input's and the loss's counts leave failed seconds out: on a Mac mini on its
    /// internal supply, input samples + errors = load count, to within a second.
    public var errors: Int64?

    public init(time: Int64, boot: Int64, input: Accumulator, load: Accumulator, charge: Accumulator,
                discharge: Accumulator, loss: Accumulator?, external: Bool, battery: BatteryState?,
                errors: Int64? = nil) {
        self.time = time
        self.boot = boot
        self.input = input
        self.load = load
        self.charge = charge
        self.discharge = discharge
        self.loss = loss
        self.external = external
        self.battery = battery
        self.errors = errors
    }
}

/// What the power port reports right now, for the window's live line. Not recorded.
public struct PowerSource: Sendable, Equatable {
    /// The adapter's name as it reports it ("140W USB-C Power Adapter"), if connected.
    public var adapterName: String?
    /// Its rated power, W.
    public var adapterWatts: Int?
    public var external: Bool
    public var charging: Bool
    /// Charge in percent as macOS shows it, `nil` without a battery.
    public var percent: Int?
    public var hasBattery: Bool
}

public enum TelemetryError: Error, Equatable, CustomStringConvertible {
    case noService
    case noTelemetry
    case missing(String)

    public var description: String {
        switch self {
        case .noService: "This Mac has no AppleSmartBattery service."
        case .noTelemetry: "This Mac reports no PowerTelemetryData."
        case .missing(let key): "PowerTelemetryData has no \(key)."
        }
    }
}

/// Reads the power controller through the IORegistry. No privileges needed.
public enum Gauge {
    /// The gauge's properties, read in one call.
    static func properties() throws(TelemetryError) -> [String: Any] {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { throw .noService }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dictionary = properties?.takeRetainedValue() as? [String: Any] else { throw .noService }
        return dictionary
    }

    /// An integer property. The registry stores signed values as unsigned 64-bit numbers.
    static func integer(_ value: Any?) -> Int64? {
        (value as? NSNumber).map { Int64(bitPattern: $0.uint64Value) }
    }

    public static func read() throws(TelemetryError) -> Reading {
        let properties = try properties()
        guard let telemetry = properties["PowerTelemetryData"] as? [String: Any] else { throw .noTelemetry }
        func accumulator(_ sum: String, _ count: String) throws(TelemetryError) -> Accumulator {
            guard let s = integer(telemetry[sum]) else { throw .missing(sum) }
            guard let c = integer(telemetry[count]) else { throw .missing(count) }
            return Accumulator(sum: s, count: c)
        }
        let input = try accumulator("AccumulatedSystemPowerIn", "SystemPowerInAccumulatorCount")
        let load = try accumulator("AccumulatedSystemLoad", "SystemLoadAccumulatorCount")
        let charge = (try? accumulator("AccumulatedBatteryPower", "BatteryPowerAccumulatorCount")) ?? .init(sum: 0, count: 0)
        let discharge = (try? accumulator("AccumulatedBatteryDischarge", "BatteryDischargeAccumulatorCount")) ?? .init(sum: 0, count: 0)
        let loss = try? accumulator("AccumulatedAdapterEfficiencyLoss", "AdapterEfficiencyLossAccumulatorCount")

        var battery: BatteryState?
        if (properties["BatteryInstalled"] as? Bool) ?? false,
           let data = properties["BatteryData"] as? [String: Any],
           let charge = integer(data["AppleRawCurrentCapacity"]) ?? integer(properties["AppleRawCurrentCapacity"]),
           let voltage = integer(properties["Voltage"]), voltage > 0 {
            battery = BatteryState(charge: charge, voltage: voltage)
        }
        let time = integer(properties["UpdateTime"]).flatMap { $0 > 1_000_000_000 ? $0 : nil } ?? Int64(Date().timeIntervalSince1970)
        return Reading(time: time, boot: bootTime(), input: input, load: load, charge: charge, discharge: discharge,
                       loss: loss, external: (properties["ExternalConnected"] as? Bool) ?? false, battery: battery,
                       errors: integer(telemetry["PowerTelemetryErrorCount"]))
    }

    /// The power port and battery as they are now.
    public static func source() -> PowerSource? {
        guard let properties = try? properties() else { return nil }
        let adapter = properties["AdapterDetails"] as? [String: Any]
        let external = (properties["ExternalConnected"] as? Bool) ?? false
        let hasBattery = (properties["BatteryInstalled"] as? Bool) ?? false
        var watts = (adapter?["Watts"] as? NSNumber)?.intValue
        if watts == 0 { watts = nil }
        return PowerSource(
            adapterName: external ? (adapter?["Name"] as? String) ?? (adapter?["Description"] as? String) : nil,
            adapterWatts: external ? watts : nil,
            external: external,
            charging: (properties["IsCharging"] as? Bool) ?? false,
            percent: hasBattery ? (properties["CurrentCapacity"] as? NSNumber)?.intValue : nil,
            hasBattery: hasBattery)
    }

    /// When the Mac booted, epoch seconds (`kern.boottime`).
    public static func bootTime() -> Int64 {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return 0 }
        return Int64(boot.tv_sec)
    }
}
