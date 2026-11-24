import Foundation

/// Where the energy came from, the window's filter. Charging is not use: energy put into the battery is counted
/// when the battery gives it back, as From Battery.
public enum Source: String, CaseIterable, Sendable, Identifiable {
    case all, battery, adapter

    public var id: Self { self }

    public var title: String {
        switch self {
        case .all: "All"
        case .battery: "Battery"
        case .adapter: "Power Adapter"
        }
    }
}

/// Recorded energy over some time: a chart bucket, or a whole period's total. Energies in mJ.
public struct Tally: Sendable, Equatable {
    public var battery: Int64 = 0
    public var adapter: Int64 = 0
    public var charge: Int64 = 0
    public var loss: Int64 = 0
    public var lossSeconds: Int64 = 0
    public var estimated: Int64 = 0
    public var measuredSeconds: Int64 = 0
    public var gapSeconds: Int64 = 0
    public var spread = false
    /// The highest second, mW (see `Quarter.peak`).
    public var peak: Int64 = 0
    public var peakBattery: Int64 = 0
    public var peakAdapter: Int64 = 0

    public init() {}

    public mutating func add(_ q: Quarter) {
        battery += q.battery
        adapter += q.adapter
        charge += q.charge
        loss += q.loss
        lossSeconds += q.lossSeconds
        estimated += q.estimated
        measuredSeconds += q.measuredSeconds
        gapSeconds += q.gapSeconds
        spread = spread || q.spread
        peak = max(peak, q.peak)
        peakBattery = max(peakBattery, q.peakBattery)
        peakAdapter = max(peakAdapter, q.peakAdapter)
    }

    public mutating func add(_ t: Tally) {
        battery += t.battery
        adapter += t.adapter
        charge += t.charge
        loss += t.loss
        lossSeconds += t.lossSeconds
        estimated += t.estimated
        measuredSeconds += t.measuredSeconds
        gapSeconds += t.gapSeconds
        spread = spread || t.spread
        peak = max(peak, t.peak)
        peakBattery = max(peakBattery, t.peakBattery)
        peakAdapter = max(peakAdapter, t.peakAdapter)
    }

    /// Measured use from `source`, mJ.
    public func measured(_ source: Source) -> Int64 {
        switch source {
        case .all: battery + adapter
        case .battery: battery
        case .adapter: adapter
        }
    }

    /// Estimated use from `source`, mJ (only ever from the battery, asleep).
    public func estimated(_ source: Source) -> Int64 {
        source == .adapter ? 0 : estimated
    }

    /// What arrived through the power cable: what the Mac used from it plus what went into the battery, mJ.
    public var cable: Int64 { adapter + charge }

    /// What the adapter drew from the wall as macOS models it, mJ; `nil` unless the model covered nearly all the
    /// measured time: within a minute, or 98 % of it, whose loss is then taken over the rest at the same rate.
    public var wall: Int64? {
        guard cable > 0 else { return cable == 0 ? 0 : nil }
        guard lossSeconds > 0 else { return nil }
        let uncovered = measuredSeconds - lossSeconds
        if uncovered <= 60 { return cable + loss }
        guard lossSeconds * 50 >= measuredSeconds * 49 else { return nil }
        return cable + Int64((Double(loss) * Double(measuredSeconds) / Double(lossSeconds)).rounded())
    }

    /// Mean power of measured use over the measured time, mW.
    public func power(_ source: Source) -> Int64? {
        measuredSeconds > 0 ? measured(source) / measuredSeconds : nil
    }

    /// The highest second's power from `source`, mW; `nil` where nothing was measured.
    public func peak(_ source: Source) -> Int64? {
        let value = switch source {
        case .all: peak
        case .battery: peakBattery
        case .adapter: peakAdapter
        }
        return value > 0 ? value : nil
    }

    public var isEmpty: Bool { measuredSeconds == 0 && gapSeconds == 0 && estimated == 0 }
}

/// How much one chart shows.
public enum Scope: String, CaseIterable, Sendable, Identifiable {
    case day, week, month, year, all

    public var id: Self { self }

    public var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .all: "All"
        }
    }

    /// One bar of the chart.
    public var unit: Calendar.Component {
        switch self {
        case .day: .hour
        case .week, .month: .day
        case .year: .month
        case .all: .month
        }
    }
}

/// One period on the calendar: the day, week, month or year containing a date, or everything recorded.
public struct Period: Sendable, Equatable {
    public var scope: Scope
    public var interval: DateInterval

    /// The period of `scope` containing `date`. `.all` needs `extent`, the recorded time.
    public init(_ scope: Scope, containing date: Date, extent: DateInterval? = nil, calendar: Calendar = .current) {
        self.scope = scope
        switch scope {
        case .day: interval = calendar.dateInterval(of: .day, for: date)!
        case .week: interval = calendar.dateInterval(of: .weekOfYear, for: date)!
        case .month: interval = calendar.dateInterval(of: .month, for: date)!
        case .year: interval = calendar.dateInterval(of: .year, for: date)!
        case .all:
            let span = extent ?? DateInterval(start: date, duration: 0)
            let start = calendar.dateInterval(of: .month, for: span.start)!.start
            let end = calendar.dateInterval(of: .month, for: max(span.end, span.start))!.end
            interval = DateInterval(start: start, end: end)
        }
    }

    /// The period before (−1) or after (+1) this one.
    public func step(_ direction: Int, calendar: Calendar = .current) -> Period {
        let component: Calendar.Component = switch scope {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        case .year, .all: .year
        }
        guard scope != .all, let date = calendar.date(byAdding: component, value: direction, to: interval.start) else {
            return self
        }
        return Period(scope, containing: date, calendar: calendar)
    }

    /// The bars: one per hour, day or month, local time. A day across a DST change has 23 or 25.
    public func buckets(calendar: Calendar = .current) -> [DateInterval] {
        var result: [DateInterval] = []
        var start = interval.start
        while start < interval.end {
            guard let next = calendar.date(byAdding: scope.unit, value: 1, to: start), next > start else { break }
            result.append(DateInterval(start: start, end: min(next, interval.end)))
            start = next
        }
        return result
    }
}

/// A period's chart: its bars and their total.
public struct Series: Sendable, Equatable {
    public struct Bar: Sendable, Equatable, Identifiable {
        public var interval: DateInterval
        public var tally: Tally
        public var id: Date { interval.start }
    }

    public var period: Period
    public var bars: [Bar]
    public var total: Tally

    /// `quarters` (sorted) summed into `period`'s bars.
    public init(period: Period, quarters: [Quarter], calendar: Calendar = .current) {
        self.period = period
        let buckets = period.buckets(calendar: calendar)
        var bars = buckets.map { Bar(interval: $0, tally: Tally()) }
        var total = Tally()
        var index = 0
        for quarter in quarters {
            let date = Date(timeIntervalSince1970: TimeInterval(quarter.start))
            guard date >= period.interval.start, date < period.interval.end else { continue }
            while index < bars.count, bars[index].interval.end <= date { index += 1 }
            guard index < bars.count else { break }
            bars[index].tally.add(quarter)
            total.add(quarter)
        }
        self.bars = bars
        self.total = total
    }
}
