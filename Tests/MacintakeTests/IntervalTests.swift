import Foundation
import SQLite3
import Testing
@testable import MacintakeCore

/// A reading `seconds` of awake time after `base`, the Mac drawing `load` mW (of which `battery` mW from the
/// battery) and charging at `charge` mW, as the controller would accumulate it.
private func reading(time: Int64, boot: Int64 = 1_000, awake: Int64, load: Int64 = 20_000, battery: Int64 = 0,
                     charge: Int64 = 0, external: Bool = true, capacity: Int64? = nil, base: Int64 = 0) -> Reading {
    let adapterSamples = battery == load ? 0 : awake
    return Reading(time: time, boot: boot,
                   input: Accumulator(sum: base + (load - battery + charge) * adapterSamples, count: adapterSamples),
                   load: Accumulator(sum: base + load * awake, count: awake),
                   charge: Accumulator(sum: charge * (charge > 0 ? awake : 0), count: charge > 0 ? awake : 0),
                   discharge: Accumulator(sum: -battery * (battery > 0 ? awake : 0), count: battery > 0 ? awake : 0),
                   loss: Accumulator(sum: 1_000 * awake, count: awake),
                   external: external,
                   battery: capacity.map { BatteryState(charge: $0, voltage: 12_000) })
}

@Suite struct IntervalTests {
    @Test func aMinuteOnTheAdapter() {
        let a = reading(time: 10_000, awake: 100)
        let b = reading(time: 10_060, awake: 160)
        let rows = Interval.rows(from: a, to: b)
        #expect(rows == [Row(start: 10_000, end: 10_060, kind: .measured, adapter: 20_000 * 60, charge: 0,
                             loss: 3_600 * 60, seconds: 60, peak: 20_000, peakAdapter: 20_000)])
    }

    @Test func charging() {
        let a = reading(time: 0, awake: 0, charge: 30_000)
        let b = reading(time: 60, awake: 60, charge: 30_000)
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.adapter == 20_000 * 60)
        #expect(row.charge == 30_000 * 60)
        #expect(row.battery == 0)
    }

    @Test func onBattery() {
        let a = reading(time: 0, awake: 0, battery: 20_000, external: false)
        let b = reading(time: 60, awake: 60, battery: 20_000, external: false)
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.battery == 20_000 * 60)
        #expect(row.adapter == 0)
    }

    @Test func adapterAndBatteryTogether() {
        let a = reading(time: 0, awake: 0, load: 120_000, battery: 10_000)
        let b = reading(time: 60, awake: 60, load: 120_000, battery: 10_000)
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.battery == 10_000 * 60)
        #expect(row.adapter == 110_000 * 60)
        #expect(row.used == 120_000 * 60)
    }

    @Test func firmwareWrapIsRemoved() {
        var b = reading(time: 60, awake: 60)
        b.load.sum += 3 << 32
        let rows = Interval.rows(from: reading(time: 0, awake: 0), to: b)
        #expect(rows.count == 1)
        #expect(rows[0].adapter == 20_000 * 60)
    }

    @Test func nonsenseIsAGap() {
        var b = reading(time: 60, awake: 60)
        b.load.sum += 123_456_789_012
        let rows = Interval.rows(from: reading(time: 0, awake: 0), to: b)
        #expect(rows == [Row(start: 0, end: 60, kind: .gap, reason: .unreadable)])
    }

    @Test func jitterIsNoSleep() {
        let rows = Interval.rows(from: reading(time: 0, awake: 0), to: reading(time: 61, awake: 59))
        #expect(rows.count == 1 && rows[0].kind == .measured)
    }

    @Test func sleepIsPlacedFromNotifications() {
        // Awake 30 s, asleep 2 h, awake 30 s.
        let a = reading(time: 0, awake: 0)
        let b = reading(time: 7_260, awake: 60)
        let rows = Interval.rows(from: a, to: b, sleeps: [Span(start: 30, end: 7_230)])
        #expect(rows.map(\.kind) == [.measured, .gap, .measured])
        #expect(rows[1] == Row(start: 30, end: 7_230, kind: .gap, reason: .sleep))
        #expect(rows[0].adapter + rows[2].adapter == 20_000 * 60)
        #expect(rows[0].seconds == 30 && rows[2].seconds == 30)
    }

    @Test func unexplainedSleepIsSpread() {
        let rows = Interval.rows(from: reading(time: 0, awake: 0), to: reading(time: 3_660, awake: 60))
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.spread })
        #expect(rows.first { $0.kind == .measured }?.seconds == 60)
        #expect(rows.first { $0.kind == .gap }?.seconds == 3_600)
    }

    @Test func sleepOnBatteryIsEstimated() {
        // 8 h asleep on battery; the charge fell 100 mAh at 12 V = 1.2 Wh, of which 60 s × 10 W was measured.
        let a = reading(time: 0, awake: 0, load: 10_000, battery: 10_000, external: false, capacity: 5_000)
        let b = reading(time: 28_860, awake: 60, load: 10_000, battery: 10_000, external: false, capacity: 4_900)
        let rows = Interval.rows(from: a, to: b, sleeps: [Span(start: 30, end: 28_830)])
        let estimate = rows.first { $0.kind == .estimated }
        let expected: Int64 = 100 * 12_000 * 36 / 10 - 10_000 * 60
        #expect(estimate?.battery == expected)
        #expect(estimate?.start == 30 && estimate?.end == 28_830)
    }

    @Test func noEstimateOnTheAdapter() {
        let a = reading(time: 0, awake: 0, capacity: 5_000)
        let b = reading(time: 28_860, awake: 60, capacity: 4_900)
        #expect(!Interval.rows(from: a, to: b).contains { $0.kind == .estimated })
    }

    @Test func restartKeepsWhatWasMeasuredSinceBoot() {
        let a = reading(time: 1_000, boot: 0, awake: 900, base: 77 << 32)
        let b = reading(time: 5_000, boot: 4_000, awake: 1_000)
        let rows = Interval.rows(from: a, to: b)
        #expect(rows.contains(Row(start: 1_000, end: 4_000, kind: .gap, reason: .restart)))
        #expect(rows.contains { $0.kind == .measured && $0.start == 4_000 && $0.end == 5_000 && $0.adapter == 20_000 * 1_000 })
    }

    @Test func aLongStretchSinceTheBootIsSpread() {
        // The recorder started long after the boot: the energy is exact, its timing isn't, so it is no minute.
        let a = reading(time: 1_000, boot: 0, awake: 900)
        let late = Interval.rows(from: a, to: reading(time: 14_000, boot: 4_000, awake: 10_000))
        let measured = late.first { $0.kind == .measured }
        #expect(measured?.spread == true && measured?.peak == 0 && measured?.adapter == 20_000 * 10_000)
        let prompt = Interval.rows(from: a, to: reading(time: 4_060, boot: 4_000, awake: 60))
        #expect(prompt.first { $0.kind == .measured }?.spread == false)
    }

    @Test func aLongStretchAroundASleepIsSpread() {
        // The recorder wasn't running, but the kernel still knows of the sleep.
        let rows = Interval.rows(from: reading(time: 0, awake: 0), to: reading(time: 10_800, awake: 3_600),
                                 sleeps: [Span(start: 60, end: 7_260)])
        let measured = rows.filter { $0.kind == .measured }
        #expect(measured.map(\.spread) == [false, true])
        #expect(measured.reduce(0) { $0 + $1.adapter } == 20_000 * 3_600)
    }

    @Test func wrapAcrossManyWraps() {
        let delta = Interval.delta(Accumulator(sum: Int64.max - 10, count: 0), Accumulator(sum: Int64.min + 50, count: 1),
                                   range: 0...600_000)
        #expect(delta?.sum == 61 && delta?.count == 1)
    }
}

/// A Mac mini's readings about a minute apart under heavy load (offsets moved, differences as read): what
/// went in at the internal supply (whose count holds only the samples taken), what the Mac used (whose count also
/// holds the seconds that failed) and the failed-sample count. The two sums are equal: no battery.
private func mini(_ time: Int64, input: Int64, sum: Int64, count: Int64, errors: Int64?) -> Reading {
    Reading(time: time, boot: 1_700_000_000, input: Accumulator(sum: sum, count: input),
            load: Accumulator(sum: sum, count: count), charge: Accumulator(sum: 0, count: 0),
            discharge: Accumulator(sum: 0, count: 0), loss: Accumulator(sum: 0, count: input), external: true,
            battery: nil, errors: errors)
}

private let underLoad = [
    mini(1_700_100_000, input: 970, sum: 33_874_887, count: 1_748, errors: 777),
    mini(1_700_100_060, input: 1_010, sum: 35_666_311, count: 1_807, errors: 796),
    mini(1_700_100_120, input: 1_044, sum: 37_172_169, count: 1_867, errors: 822),
    mini(1_700_100_180, input: 1_080, sum: 38_884_139, count: 1_926, errors: 845),
    mini(1_700_100_240, input: 1_100, sum: 39_795_392, count: 1_986, errors: 885),
]

@Suite struct FailedSampleTests {
    @Test func theLoadCountIncludesTheFailedSeconds() {
        for (a, b) in zip(underLoad, underLoad.dropFirst()) {
            #expect((b.input.count - a.input.count) + (b.errors! - a.errors!) == b.load.count - a.load.count)
        }
    }

    /// Taken as they were, the sums made these minutes 30.4, 25.1, 29.0 and 15.2 W: the failed seconds as 0 W.
    @Test func failedSecondsTakeTheMeanOfTheSampledOnes() {
        var means: [Double] = []
        for (a, b) in zip(underLoad, underLoad.dropFirst()) {
            let counted = b.load.count - a.load.count, sampled = counted - (b.errors! - a.errors!)
            let sum = b.load.sum - a.load.sum
            let rows = Interval.rows(from: a, to: b)
            #expect(rows.count == 1)
            let row = rows[0]
            #expect(row.kind == .measured && row.fill == .mean)
            #expect(row.used == scaled(sum, counted, sampled))
            #expect(row.used == row.adapter && row.battery == 0)
            #expect(row.samples == scaled(sampled, row.seconds, counted))
            #expect(Double(sum) / Double(counted) / 1000 < 31)
            means.append(Double(row.used) / Double(counted) / 1000)
        }
        #expect(means.map { ($0 * 10).rounded() / 10 } == [44.8, 44.3, 47.6, 45.6])
    }

    @Test func aStretchWithoutASampleIsAGapNotZero() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 100, sum: 5_000_000, count: 260, errors: 160)
        let rows = Interval.rows(from: a, to: b)
        #expect(rows == [Row(start: 0, end: 60, kind: .gap, reason: .unsampled)])
        let quarter = Quarter.rollUp(rows)[0]
        #expect(quarter.gapSeconds == 60 && quarter.measuredSeconds == 0 && quarter.adapter == 0)
    }

    @Test func withoutAFailedSampleCountTheSumsAreTakenAsTheyAre() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: nil)
        let b = mini(60, input: 130, sum: 5_900_000, count: 260, errors: nil)
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.used == 900_000 && row.samples == nil && row.fill == .none)
        // Known before but not after (or the other way round): unknown too.
        let c = mini(60, input: 130, sum: 5_900_000, count: 260, errors: 130)
        #expect(Interval.rows(from: a, to: c)[0].samples == nil)
    }

    @Test func everySecondSampledIsNoFill() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 160, sum: 5_900_000, count: 260, errors: 100)
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.used == 900_000 && row.samples == 60 && row.fill == .none)
    }

    @Test func anInconsistentFailedSampleCountIsIgnored() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        // More failed than counted; fewer than before (a reset without a restart).
        for errors: Int64 in [161 + 60, 99] {
            let b = mini(60, input: 160, sum: 5_900_000, count: 260, errors: errors)
            let row = Interval.rows(from: a, to: b)[0]
            #expect(row.used == 900_000 && row.samples == nil && row.fill == .none)
        }
        // A load the samples left can't hold: the count doesn't mean what it says, so the sums stand as they are.
        let b = mini(60, input: 160, sum: 5_000_000 + 2 * Interval.maxLoad, count: 260, errors: 159)
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.used == 2 * Interval.maxLoad && row.samples == nil)
    }

    @Test func aWrapIsRemovedWhenSamplesFailed() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        var b = mini(60, input: 120, sum: 5_000_000 + 20 * 40_000, count: 260, errors: 140)
        b.load.sum += 5 << 32
        let row = Interval.rows(from: a, to: b)[0]
        #expect(row.used == 60 * 40_000 && row.fill == .mean)
    }

    /// Over a long stretch (the recorder wasn't running) the count alone admits two values of a wrapped sum; the
    /// samples taken bound it to one.
    @Test func theSamplesTakenBoundAWrap() {
        let sum: Int64 = 4_000 * 30_000
        let a = Accumulator(sum: 0, count: 0)
        let b = Accumulator(sum: sum + Interval.step, count: 8_000)
        #expect(Interval.delta(a, b, range: 0...Interval.maxLoad)?.sum == b.sum)                 // ambiguous: wrong
        #expect(Interval.delta(a, b, range: 0...Interval.maxLoad, samples: 4_000)?.sum == sum)
        #expect(Interval.delta(a, b, range: 0...Interval.maxLoad, samples: 8_001) == nil)
    }

    @Test func failedSecondsAreSharedAcrossASleep() {
        // Awake 30 s, asleep 2 h, awake 30 s; 20 of the 60 awake seconds failed.
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        let b = mini(7_260, input: 40, sum: 40 * 30_000, count: 60, errors: 20)
        let rows = Interval.rows(from: a, to: b, sleeps: [Span(start: 30, end: 7_230)])
        #expect(rows.map(\.kind) == [.measured, .gap, .measured])
        #expect(rows[0].used + rows[2].used == 60 * 30_000)
        #expect(rows[0].samples == 20 && rows[2].samples == 20)
        #expect(rows[0].fill == .mean && rows[2].fill == .mean)
    }

    @Test func failedSecondsSinceTheBootCountAfterARestart() {
        let a = mini(1_000, input: 900, sum: 77 << 32, count: 900, errors: 0)
        var b = mini(5_000, input: 800, sum: 800 * 25_000, count: 1_000, errors: 200)
        b.boot = 4_000
        let rows = Interval.rows(from: a, to: b)
        let measured = rows.first { $0.kind == .measured }
        #expect(measured?.used == 1_000 * 25_000 && measured?.samples == 800 && measured?.fill == .mean)
    }

    @Test func scalingRoundsHalfAwayFromZero() {
        #expect(scaled(5, 1, 2) == 3)
        #expect(scaled(-5, 1, 2) == -3)
        #expect(scaled(4, 1, 3) == 1)
        #expect(scaled(-4, 1, 3) == -1)
        #expect(scaled(1_791_424, 59, 40) == 2_642_350)
        #expect(scaled(Int64.max / 2, 4, 4) == Int64.max / 2)                       // no overflow in between
    }

    @Test func aReadingWithoutTheCountDecodes() throws {
        let old = #"{"time":1,"boot":0,"input":{"sum":0,"count":0},"load":{"sum":5,"count":1},"charge":{"sum":0,"count":0},"discharge":{"sum":0,"count":0},"external":true}"#
        let reading = try JSONDecoder().decode(Reading.self, from: Data(old.utf8))
        #expect(reading.errors == nil && reading.load.sum == 5)
    }
}

@Suite struct QuarterTests {
    @Test func rowsSplitByTimeAndTotalsStayExact() {
        let row = Row(start: 870, end: 930, kind: .measured, battery: 1_001, adapter: 2_003, charge: 7, loss: 13)
        let quarters = Quarter.rollUp([row])
        #expect(quarters.map(\.index) == [0, 1])
        #expect(quarters.reduce(0) { $0 + $1.battery } == 1_001)
        #expect(quarters.reduce(0) { $0 + $1.adapter } == 2_003)
        #expect(quarters.reduce(0) { $0 + $1.measuredSeconds } == 60)
        #expect(quarters[0].adapter == 2_003 / 2)
    }

    @Test func gapsCountSeconds() {
        let quarters = Quarter.rollUp([Row(start: 0, end: 2_700, kind: .gap, reason: .sleep)])
        #expect(quarters.map(\.gapSeconds) == [900, 900, 900])
    }
}

@Suite struct WallTests {
    @Test func aFewMinutesWithoutTheLossModelAreTakenAtTheSameRate() {
        var t = Tally()
        t.adapter = 3_600_000_000; t.measuredSeconds = 54_914; t.lossSeconds = 54_734; t.loss = 360_000_000
        #expect(t.wall == 3_961_183_908)                                // the loss taken over all 54 914 s
        t.lossSeconds = 50_000                                          // 91 %: too little to go on
        #expect(t.wall == nil)
    }
}

@Suite struct PeakTests {
    @Test func aMinuteTakesTheSensorsHighestSecond() throws {
        // A minute on the adapter, 45 W on average; the SMC's highest second was 92 W.
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        let b = mini(60, input: 60, sum: 60 * 45_000, count: 60, errors: 0)
        let sensed = Sensed(samples: 60, load: 60 * 45_000, peaks: Peaks(used: 92_000, adapter: 92_000))
        let row = try #require(Interval.rows(from: a, to: b, sensed: sensed).first)
        #expect(row.peak == 92_000 && row.peakAdapter == 92_000 && row.peakBattery == 0)
    }

    @Test func withoutTheSensorThePeakIsTheMean() throws {
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        let b = mini(60, input: 60, sum: 60 * 45_000, count: 60, errors: 0)
        let row = try #require(Interval.rows(from: a, to: b).first)
        #expect(row.peak == 45_000 && row.peakAdapter == 45_000)
    }

    @Test func aPeakIsNeverBelowTheMean() throws {
        // The sensor read only half the minute, and lower than the controller counted.
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        let b = mini(60, input: 60, sum: 60 * 45_000, count: 60, errors: 0)
        let sensed = Sensed(samples: 30, load: 30 * 40_000, peaks: Peaks(used: 41_000, adapter: 41_000))
        let row = try #require(Interval.rows(from: a, to: b, sensed: sensed).first)
        #expect(row.peak == 45_000)
    }

    @Test func theLogKeepsTheHighestSecondBySource() throws {
        var log = SensorLog()
        log.add(SMC.Sample(load: 40, input: 40, battery: 0), at: 1)
        log.add(SMC.Sample(load: 88.5, input: 60, battery: 28.5), at: 2)
        log.add(SMC.Sample(load: 70, input: 70, battery: -5), at: 3)
        let sensed = try #require(log.sensed(after: 0, through: 3))
        #expect(sensed.peaks == Peaks(used: 88_500, battery: 28_500, adapter: 70_000))
        #expect(sensed.scaled(by: 0.5).peaks == Peaks(used: 44_250, battery: 14_250, adapter: 35_000))
    }

    @Test func aMinuteStraddlingQuartersIsThePeakOfBoth() {
        // 14:59:30 to 15:00:30 peaking at 95 W, then a quieter minute inside the second quarter.
        let rows = [Row(start: 870, end: 930, kind: .measured, adapter: 90_000 * 60, seconds: 60,
                        peak: 95_000, peakAdapter: 95_000),
                    Row(start: 930, end: 990, kind: .measured, battery: 10_000 * 60, adapter: 20_000 * 60, seconds: 60,
                        peak: 40_000, peakBattery: 12_000, peakAdapter: 28_000)]
        let quarters = Quarter.rollUp(rows)
        #expect(quarters.map(\.peak) == [95_000, 95_000])
        #expect(quarters.map(\.peakBattery) == [0, 12_000])
        var tally = Tally()
        quarters.forEach { tally.add($0) }
        #expect(tally.peak(.all) == 95_000 && tally.peak(.battery) == 12_000 && tally.peak(.adapter) == 95_000)
    }

    @Test func spreadRowsAndGapsSetNoPeak() {
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        let b = mini(3_600, input: 600, sum: 600 * 50_000, count: 600, errors: 0)
        let rows = Interval.rows(from: a, to: b, sensed: Sensed(samples: 600, load: 600 * 50_000,
                                                                 peaks: Peaks(used: 90_000, adapter: 90_000)))
        #expect(rows.contains { $0.spread })
        var tally = Tally()
        Quarter.rollUp(rows).forEach { tally.add($0) }
        #expect(tally.peak(.all) == nil)
    }

    @Test func recordingKeepsTheHigherPeak() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(url: folder.appending(path: "peaks.sqlite"))
        let reading = mini(960, input: 60, sum: 0, count: 60, errors: 0)
        try store.record([Row(start: 900, end: 960, kind: .measured, adapter: 80_000 * 60, seconds: 60,
                              peak: 96_000, peakAdapter: 96_000)], reading: reading, now: 960)
        try store.record([Row(start: 960, end: 1_020, kind: .measured, adapter: 30_000 * 60, seconds: 60,
                              peak: 35_000, peakAdapter: 35_000)], reading: reading, now: 1_020)
        #expect(try store.quarters(from: 0, to: 2_000).first?.peak == 96_000)
        #expect(try store.total().peak == 96_000)
        #expect(try store.rows(since: 0).map(\.peak) == [96_000, 35_000])
    }
}

@Suite struct StoreTests {
    @Test func recordsOnceAndRollsUp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(url: folder.appending(path: "test.sqlite"))
        let a = reading(time: 900, awake: 0)
        let b = reading(time: 960, awake: 60)
        let rows = Interval.rows(from: a, to: b)
        try store.record(rows, reading: b, now: 960)
        try store.record(rows, reading: b, now: 960)               // again: never counted twice
        let quarters = try store.quarters(from: 0, to: 2_000)
        #expect(quarters.count == 1)
        #expect(quarters[0].adapter == 20_000 * 60)
        let last = try store.reading()
        #expect(last == b)
        let stored = try store.rows(since: 0)
        #expect(stored == rows)
        let reader = try Store(url: folder.appending(path: "test.sqlite"), readOnly: true)
        let extent = try reader.extent()
        #expect(extent?.first == 900)
    }

    @Test func recordsWhatWasSampledAndHowTheRestWasFilled() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try Store(url: folder.appending(path: "test.sqlite"))
        let rows = [
            Row(start: 0, end: 60, kind: .measured, adapter: 60 * 40_000, samples: 40, fill: .mean),
            Row(start: 60, end: 120, kind: .measured, adapter: 60 * 90_000, samples: 0, fill: .sensor),
            Row(start: 120, end: 180, kind: .gap, reason: .unsampled),
            Row(start: 180, end: 240, kind: .measured, adapter: 60 * 20_000, samples: 60),
        ]
        var calibration = Calibration()
        calibration.controller = 1_000
        calibration.sensor = 1_020
        try store.record(rows, reading: mini(240, input: 0, sum: 0, count: 0, errors: 0), now: 240,
                         calibration: calibration)
        #expect(try store.rows(since: 0) == rows)
        #expect(try store.calibration() == calibration)
        let q = try #require(try store.quarters(from: 0, to: 900).first)
        #expect(q.measuredSeconds == 180 && q.gapSeconds == 60)
    }
}

@Suite struct SeriesTests {
    @Test func dayHasHourBarsAndTotals() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        let date = Date(timeIntervalSince1970: 1_795_300_000)
        let period = Period(.day, containing: date, calendar: calendar)
        var q = Quarter(index: Int64(period.interval.start.timeIntervalSince1970) / 900 + 5)
        q.adapter = 3_600_000
        q.measuredSeconds = 900
        let series = Series(period: period, quarters: [q], calendar: calendar)
        #expect(series.bars.count == 24)
        #expect(series.bars[1].tally.adapter == 3_600_000)
        #expect(series.total.measured(.all) == 3_600_000)
        #expect(Format.energy(series.total.measured(.all)) == "1.00 Wh")
    }

    @Test func dstDayHas23Hours() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Zurich")!
        let date = calendar.date(from: DateComponents(year: 2026, month: 3, day: 29, hour: 12))!
        #expect(Period(.day, containing: date, calendar: calendar).buckets(calendar: calendar).count == 23)
    }
}

/// A minute on a Mac mini under load: its counters at either end, and what the SMC's `PSTR` read each second in
/// between. The controller sampled 31 of the 60 seconds, the ones under about 80 W.
private let minuteStart = mini(1_700_105_673, input: 1_309, sum: 49_030_746, count: 2_698, errors: 1_388)
private let minuteEnd = mini(1_700_105_733, input: 1_340, sum: 50_332_703, count: 2_758, errors: 1_417)
private let minuteSensor: [Double] = [
    37.6, 38.9, 40.3, 39.9, 42.7, 35.8, 53.4, 82.7, 88.8, 84.0, 80.7, 35.7, 37.0, 78.7, 87.8, 85.5, 90.1, 78.5, 83.9,
    91.9, 46.2, 41.1, 46.7, 39.0, 60.5, 90.0, 87.3, 85.2, 94.4, 51.9, 34.6, 39.3, 44.3, 38.7, 44.9, 36.3, 35.5, 37.3,
    42.6, 41.9, 90.7, 81.5, 83.7, 85.2, 42.3, 40.1, 40.6, 40.2, 40.5, 41.1, 90.3, 87.2, 81.9, 88.3, 52.7, 81.3, 76.8,
    76.7, 85.8, 87.9,
]

private func log(_ watts: [Double], from start: Int64, battery: Double = 0) -> SensorLog {
    var log = SensorLog()
    for (index, value) in watts.enumerated() {
        log.add(SMC.Sample(load: value, input: value - battery, battery: battery), at: Double(start + Int64(index)) + 0.4)
    }
    return log
}

@Suite struct SensorTests {
    @Test func theSensorMeasuresAMinuteTheControllerDidntFullySample() throws {
        let sensed = try #require(log(minuteSensor, from: minuteStart.time).sensed(after: minuteStart.time,
                                                                                through: minuteEnd.time))
        #expect(sensed.samples == 60)
        let row = Interval.rows(from: minuteStart, to: minuteEnd, sensed: sensed)[0]
        #expect(row.fill == .sensor && row.samples == 31 && row.kind == .measured)
        #expect(row.used == sensed.load && row.adapter == row.used)
        let watts = Double(row.used) / 60_000
        #expect(abs(watts - 62.1) < 0.05)
        // At the mean of the seconds sampled it would have been 42.0 W; as the sums were, 21.7 W.
        let mean = Interval.rows(from: minuteStart, to: minuteEnd)[0]
        #expect(mean.fill == .mean && abs(Double(mean.used) / 60_000 - 42.0) < 0.05)
        #expect(abs(Double(minuteEnd.load.sum - minuteStart.load.sum) / 60_000 - 21.7) < 0.05)
    }

    @Test func aMinuteWithoutASampleIsMeasuredByTheSensor() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 100, sum: 5_000_000, count: 260, errors: 160)
        let sensed = log(Array(repeating: 90, count: 60), from: 0).sensed(after: 0, through: 60)
        let row = Interval.rows(from: a, to: b, sensed: sensed)[0]
        #expect(row.kind == .measured && row.fill == .sensor && row.samples == 0)
        #expect(row.adapter == 90_000 * 60 && row.battery == 0)                  // a Mac mini: no battery to draw on
        #expect(row.loss == nil)                                                    // nothing to model it from
    }

    @Test func theSensorNeverCountsLessThanTheController() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 159, sum: 5_000_000 + 59 * 50_000, count: 260, errors: 101)
        let sensed = Sensed(samples: 60, load: 60 * 40_000)
        let row = Interval.rows(from: a, to: b, sensed: sensed)[0]
        #expect(row.fill == .sensor && row.used == 59 * 50_000)
    }

    @Test func theSensorIsScaledToTheSecondsCounted() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 110, sum: 5_000_000 + 10 * 30_000, count: 259, errors: 149)
        // 57 samples over the 59 seconds counted: their mean, for all 59.
        let row = Interval.rows(from: a, to: b, sensed: Sensed(samples: 57, load: 57 * 70_000))[0]
        #expect(row.fill == .sensor && row.used == 59 * 70_000)
    }

    @Test func tooFewSensorSamplesFallBackToTheMean() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 130, sum: 5_000_000 + 30 * 30_000, count: 260, errors: 130)
        // The sensor read under half the minute: too little to stand for it.
        let row = Interval.rows(from: a, to: b, sensed: Sensed(samples: 20, load: 20 * 70_000))[0]
        #expect(row.fill == .mean && row.used == 60 * 30_000)
    }

    @Test func everySecondSampledNeedsNoSensor() {
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 160, sum: 5_000_000 + 60 * 30_000, count: 260, errors: 100)
        let row = Interval.rows(from: a, to: b, sensed: Sensed(samples: 60, load: 60 * 31_000))[0]
        #expect(row.fill == .none && row.used == 60 * 30_000)
    }

    @Test func onBatteryTheSensorSplitsBySource() {
        // On battery, drawing 40 W, half the seconds failed: the battery gave it all.
        var a = reading(time: 0, awake: 0, load: 40_000, battery: 40_000, external: false)
        var b = reading(time: 60, awake: 30, load: 40_000, battery: 40_000, external: false)
        b.load.count = 60
        a.errors = 0
        b.errors = 30
        let sensed = log(Array(repeating: 70, count: 60), from: 0, battery: 70).sensed(after: 0, through: 60)
        let row = Interval.rows(from: a, to: b, sensed: sensed)[0]
        #expect(row.fill == .sensor && row.battery == 70_000 * 60 && row.adapter == 0)
    }

    @Test func theLossFollowsWhatTheAdapterDelivered() {
        var a = reading(time: 0, awake: 0)
        var b = reading(time: 60, awake: 30)                                      // 30 samples of 20 W, 1 mWh loss each
        b.load.count = 60
        a.errors = 0
        b.errors = 30
        let row = Interval.rows(from: a, to: b, sensed: Sensed(samples: 60, load: 60 * 30_000))[0]
        #expect(row.fill == .sensor && row.adapter == 60 * 30_000)
        #expect(row.loss == Int64(3_600 * 30 * 3))                                 // 3 × what was delivered
    }

    @Test func theLogCoversAfterTheStartThroughTheEnd() {
        var log = SensorLog()
        for t in 0...10 { log.add(SMC.Sample(load: 1, input: 1, battery: -0.5), at: Double(t)) }
        let sensed = log.sensed(after: 2, through: 5)
        #expect(sensed == Sensed(samples: 3, load: 3_000, fromBattery: 0, intoBattery: 1_500,
                                 peaks: Peaks(used: 1_000, adapter: 1_000)))
        log.forget(through: 5)
        #expect(log.sensed(after: 0, through: 5) == nil)
        #expect(log.sensed(after: 0, through: 10)?.samples == 5)
    }

    @Test func aMinuteWithoutASampleTakesTheLearntLoss() throws {
        // The controller sampled none of the minute; the sensor read 90 W on the adapter.
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        let b = mini(60, input: 0, sum: 0, count: 60, errors: 60)
        let sensed = Sensed(samples: 60, load: 60 * 90_000)
        let without = try #require(Interval.rows(from: a, to: b, sensed: sensed).first)
        #expect(without.adapter == 5_400_000 && without.loss == nil)
        let with = try #require(Interval.rows(from: a, to: b, sensed: sensed, lossRatio: 0.1).first)
        #expect(with.adapter == 5_400_000 && with.loss == 540_000)
    }

    @Test func theLossIsLearntFromTheSecondsSampled() {
        var calibration = Calibration()
        #expect(calibration.lossRatio == nil)
        // 40 of 60 seconds sampled at 45 W, with 10 % modelled loss: 1 800 000 mJ in, 180 000 mJ = 50 000 µWh lost.
        let a = mini(0, input: 0, sum: 0, count: 0, errors: 0)
        var b = mini(60, input: 40, sum: 40 * 45_000, count: 60, errors: 20)
        b.loss = Accumulator(sum: 50_000, count: 40)
        calibration.learnLoss(from: a, to: b)
        #expect(abs((calibration.lossRatio ?? 0) - 0.1) < 1e-9)
    }

    @Test func aCalibrationSavedBeforeTheLossDecodes() throws {
        let old = Data(#"{"controller":120,"sensor":100}"#.utf8)
        let calibration = try JSONDecoder().decode(Calibration.self, from: old)
        #expect(calibration.factor == 1.2 && calibration.lossRatio == nil)
    }

    @Test func calibrationComparesOnlyFullySampledMinutes() {
        var calibration = Calibration()
        #expect(calibration.factor == 1)
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let full = mini(60, input: 160, sum: 5_000_000 + 60 * 30_000, count: 260, errors: 100)
        calibration.compare(from: a, to: full, sensed: Sensed(samples: 60, load: 60 * 30_600))
        #expect(abs(calibration.factor - 30_000.0 / 30_600) < 1e-9)
        // A minute with failed samples, one the sensor barely read, or one they disagree on by far: not compared.
        let before = calibration
        let failed = mini(60, input: 150, sum: 5_000_000 + 50 * 30_000, count: 260, errors: 110)
        calibration.compare(from: a, to: failed, sensed: Sensed(samples: 60, load: 60 * 40_000))
        calibration.compare(from: a, to: full, sensed: Sensed(samples: 30, load: 30 * 30_000))
        calibration.compare(from: a, to: full, sensed: Sensed(samples: 60, load: 60 * 60_000))
        calibration.compare(from: a, to: full, sensed: nil)
        #expect(calibration == before)
        // Without a failed-sample count nothing is known to be fully sampled.
        let unknown = mini(0, input: 100, sum: 5_000_000, count: 200, errors: nil)
        calibration.compare(from: unknown, to: full, sensed: Sensed(samples: 60, load: 60 * 30_000))
        #expect(calibration == before)
    }

    @Test func calibrationFollowsRecentMinutes() {
        var calibration = Calibration()
        let a = mini(0, input: 100, sum: 5_000_000, count: 200, errors: 100)
        let b = mini(60, input: 160, sum: 5_000_000 + 60 * 30_000, count: 260, errors: 100)
        calibration.compare(from: a, to: b, sensed: Sensed(samples: 60, load: 60 * 32_000))
        for _ in 0..<200 { calibration.compare(from: a, to: b, sensed: Sensed(samples: 60, load: 60 * 29_400)) }
        #expect(abs(calibration.factor - 30_000.0 / 29_400) < 1e-4)
        #expect(Sensed(samples: 60, load: 1_000, fromBattery: -3).scaled(by: 1.5) == Sensed(samples: 60, load: 1_500,
                                                                                            fromBattery: -5))
    }
}
