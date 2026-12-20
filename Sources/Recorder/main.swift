import Foundation
import IOKit
import IOKit.pwr_mgt
import notify
import os

// The recorder: a small background agent (a launch agent the app installs) that records what the Mac uses.
// It reads the power controller each time the controller publishes (about once a minute), turns the change since
// the last reading into rows (`Interval`) and writes them. It notes when the Mac sleeps and wakes, so the time the
// controller didn't count is placed exactly. It also reads the SMC's power sensors once a second, for each minute's
// highest second and to measure the seconds the controller fails to sample (`SensorLog`).
// Asleep it is idle; launchd keeps it running.

let log = Logger(subsystem: Paths.identifier, category: "recorder")

/// The sleeps seen while running, newest last, enough to cover any stretch between two readings.
nonisolated(unsafe) var sleeps: [Span] = []
nonisolated(unsafe) var asleepSince: Int64?
nonisolated(unsafe) var rootPort: io_connect_t = 0
/// The SMC's samples since the last reading, and the sensor's calibration against the controller.
nonisolated(unsafe) var sensorLog = SensorLog()
nonisolated(unsafe) var calibration = Calibration()

func now() -> Int64 { Int64(Date().timeIntervalSince1970) }

/// The last sleep the kernel knows of (`kern.sleeptime` to `kern.waketime`), for sleeps from before the recorder ran.
func kernelSleep() -> Span? {
    func time(_ name: String) -> Int64? {
        var value = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0, value.tv_sec > 0 else { return nil }
        return Int64(value.tv_sec)
    }
    guard let start = time("kern.sleeptime"), let end = time("kern.waketime"), end > start else { return nil }
    return Span(start: start, end: end)
}

let store: Store
do {
    store = try Store(url: Paths.database)
} catch {
    log.fault("cannot open the database: \(error, privacy: .public)")
    exit(1)
}
calibration = (try? store.calibration()) ?? Calibration()
nonisolated(unsafe) let smc = SMC()                                 // used on the main queue only
if smc == nil { log.error("cannot read the SMC: minutes the controller doesn't fully sample are filled at their mean") }

/// Samples the SMC once a second.
let sampler = DispatchSource.makeTimerSource(queue: .main)
sampler.setEventHandler {
    if let sample = smc?.sample() { sensorLog.add(sample, at: Date().timeIntervalSince1970) }
}
sampler.schedule(deadline: .now(), repeating: 1, leeway: .milliseconds(100))
if smc != nil { sampler.resume() }

/// Reads the controller; when it published something new, records the change since the last reading. Returns
/// when the next publication is due.
func record() -> TimeInterval {
    let reading: Reading
    do {
        reading = try Gauge.read()
    } catch {
        log.error("cannot read the power controller: \(error.description, privacy: .public)")
        return 60
    }
    let last = try? store.reading()
    if let last, last.time == reading.time { return 3 }             // not published yet
    var known = sleeps
    if let kernel = kernelSleep() { known.append(kernel) }
    // What the SMC read meanwhile, as is to calibrate it, and calibrated to fill what the controller didn't sample.
    let sensed = last.flatMap { sensorLog.sensed(after: $0.time, through: reading.time) }
    let rows = last.map {
        Interval.rows(from: $0, to: reading, sleeps: known, sensed: sensed?.scaled(by: calibration.factor),
                      lossRatio: calibration.lossRatio)
    } ?? []
    var compared = calibration
    if let last {
        compared.compare(from: last, to: reading, sensed: sensed)
        compared.learnLoss(from: last, to: reading)
    }
    do {
        try store.record(rows, reading: reading, now: now(), calibration: compared)
        calibration = compared
        sensorLog.forget(through: reading.time)
        notify_post(Paths.recorded)
        if rows.contains(where: { $0.kind == .gap && $0.reason == .unreadable }) {
            log.error("counters made no sense from \(last?.time ?? 0) to \(reading.time): left as a gap")
        }
    } catch {
        log.error("cannot record: \(error, privacy: .public)")
        return 60
    }
    if let oldest = sleeps.firstIndex(where: { $0.end >= reading.time - 3600 }) {
        sleeps.removeFirst(oldest)
    } else {
        sleeps.removeAll()
    }
    // The controller publishes every 60 s; read just after the next one.
    let due = TimeInterval(reading.time + 61 - now())
    return min(max(due, 2), 65)
}

let timer = DispatchSource.makeTimerSource(queue: .main)
func schedule(_ delay: TimeInterval) {
    timer.schedule(deadline: .now() + delay, leeway: .milliseconds(500))
}
timer.setEventHandler { schedule(record()) }

// Sleep and wake (IOMessage.h: iokit_common_msg(x) = 0xE0000000 | x; the macros don't import). The callback must allow sleep promptly, or the Mac waits 30 s for it.
let callback: IOServiceInterestCallback = { _, _, message, argument in
    switch message {
    case 0xE000_0280:                                          // kIOMessageSystemWillSleep
        asleepSince = now()
        IOAllowPowerChange(rootPort, Int(bitPattern: argument))
    case 0xE000_0270:                                          // kIOMessageCanSystemSleep
        IOAllowPowerChange(rootPort, Int(bitPattern: argument))
    case 0xE000_0300:                                          // kIOMessageSystemHasPoweredOn
        if let start = asleepSince { sleeps.append(Span(start: start, end: now())) }
        asleepSince = nil
        schedule(5)                                                // the controller publishes soon after waking
    default:
        break
    }
}
var notifier: IONotificationPortRef?
var notifierObject: io_object_t = 0
rootPort = IORegisterForSystemPower(nil, &notifier, callback, &notifierObject)
if rootPort != 0, let notifier {
    IONotificationPortSetDispatchQueue(notifier, .main)
} else {
    log.error("cannot register for sleep notifications: sleeps are placed from the kernel's last one only")
}

signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler { exit(0) }
termination.resume()

schedule(0)
timer.resume()
dispatchMain()
