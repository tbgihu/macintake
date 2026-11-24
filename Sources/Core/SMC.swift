import Foundation
import IOKit

/// The System Management Controller's power sensors. Readable without privileges. They read what is happening right
/// now, so they are sampled once a second: by the window for the live figure while it is visible, and by the recorder
/// while the power controller fails samples (see `SensorLog`). Recorded energy otherwise comes from the power
/// controller's counters (`Gauge`).
///
/// - `PSTR`: what the Mac uses, W. On a Mac mini it is `PDTR` a second later.
/// - `PDTR`: what goes into the Mac at its power port, W.
/// - `SBAP`: battery power, W, positive while discharging and negative while charging.
///
/// They agree with each other: PSTR = PDTR + SBAP, to the sensors' timing.
public final class SMC {
    public struct Sample: Sendable, Equatable {
        public var load: Double
        public var input: Double
        /// Positive out of the battery, negative into it. Zero without a battery.
        public var battery: Double

        public init(load: Double, input: Double, battery: Double) {
            self.load = load
            self.input = input
            self.battery = battery
        }
    }

    private var connection: io_connect_t = 0
    private var keys: [UInt32: (size: UInt32, type: UInt32)] = [:]

    public init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        guard read("PSTR") != nil else {
            IOServiceClose(connection)
            return nil
        }
    }

    deinit { IOServiceClose(connection) }

    public func sample() -> Sample? {
        guard let load = read("PSTR") else { return nil }
        return Sample(load: max(load, 0), input: max(read("PDTR") ?? 0, 0), battery: read("SBAP") ?? 0)
    }

    // The kernel's SMCKeyData_t, 80 bytes: key at 0, keyInfo.dataSize at 28, keyInfo.dataType at 32, result at 40,
    // data8 (the command) at 42, bytes at 48. Built by offset: Swift's layout of the C struct differs.
    private static let readKey: UInt8 = 5, keyInfo: UInt8 = 9
    private static let float = fourCharacterCode("flt ")

    /// A float key's value, `nil` if this Mac doesn't have it.
    private func read(_ name: String) -> Double? {
        let key = Self.fourCharacterCode(name)
        if keys[key] == nil {
            var input = [UInt8](repeating: 0, count: 80)
            Self.put(key, into: &input, at: 0)
            input[42] = Self.keyInfo
            guard let info = call(input), info[40] == 0 else { return nil }
            keys[key] = (Self.get(info, at: 28), Self.get(info, at: 32))
        }
        guard let (size, type) = keys[key], type == Self.float, size == 4 else { return nil }
        var input = [UInt8](repeating: 0, count: 80)
        Self.put(key, into: &input, at: 0)
        Self.put(size, into: &input, at: 28)
        input[42] = Self.readKey
        guard let output = call(input), output[40] == 0 else { return nil }
        let value = output[48..<52].withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
        return value.isFinite ? Double(value) : nil
    }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: 80)
        var size = 80
        let result = input.withUnsafeBytes { i in
            output.withUnsafeMutableBytes { o in
                IOConnectCallStructMethod(connection, 2, i.baseAddress, 80, o.baseAddress, &size)
            }
        }
        return result == KERN_SUCCESS ? output : nil
    }

    private static func fourCharacterCode(_ string: String) -> UInt32 {
        string.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func put(_ value: UInt32, into bytes: inout [UInt8], at offset: Int) {
        withUnsafeBytes(of: value) { for (index, byte) in $0.enumerated() { bytes[offset + index] = byte } }
    }

    private static func get(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        bytes[offset..<offset + 4].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    }
}
