import Foundation
import Observation
import notify

/// What the window shows. Reads the database read-only, on demand: when the period, scope or source changes, and
/// when the recorder posts that it wrote (`Paths.recorded`), so an open window stays current without polling.
@MainActor
@Observable
final class Model {
    /// One minute of the last hour's sparkline: a measured row's mean power, or a break.
    struct Point: Identifiable, Equatable {
        var start: Date
        var end: Date
        var battery: Double
        var adapter: Double
        /// The minute's highest second, mW.
        var peak: Peaks
        var id: Date { start }
    }

    var scope: Scope = Scope(rawValue: UserDefaults.standard.string(forKey: "scope") ?? "") ?? .day {
        didSet {
            UserDefaults.standard.set(scope.rawValue, forKey: "scope")
            period = Period(scope, containing: anchor, extent: extent)
            load()
        }
    }
    var source: Source = Source(rawValue: UserDefaults.standard.string(forKey: "source") ?? "") ?? .all {
        didSet { UserDefaults.standard.set(source.rawValue, forKey: "source") }
    }
    var metric: Metric = Metric(rawValue: UserDefaults.standard.string(forKey: "metric") ?? "") ?? .energy {
        didSet { UserDefaults.standard.set(metric.rawValue, forKey: "metric") }
    }

    private(set) var period: Period
    private(set) var series: Series?
    /// The live figure, which the recorder's last minute seeds.
    let live = Live()
    private(set) var recent: [Point] = []
    private(set) var power: PowerSource?
    private(set) var extent: DateInterval?
    /// Everything recorded, since `extent.start`.
    private(set) var allTime = Tally()
    private(set) var problem: String?
    /// The recorder has written at least once.
    private(set) var recording = false

    /// The date the shown period was chosen around, kept across scope changes.
    private var anchor = Date()
    private var store: Store?
    private var token: Int32 = NOTIFY_TOKEN_INVALID

    enum Metric: String, CaseIterable, Identifiable {
        case energy, power
        var id: Self { self }
        var title: String { self == .energy ? "Energy" : "Average Power" }
    }

    init() {
        period = Period(.day, containing: Date())
        period = Period(scope, containing: anchor)
        notify_register_dispatch(Paths.recorded, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.load() }
        }
        // A new day while the window stays open on today: follow it.
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dayChanged() }
        }
        load()
    }

    var isCurrent: Bool { period.interval.contains(Date()) || scope == .all }
    var canGoBack: Bool { scope != .all && (extent.map { period.interval.start > $0.start } ?? false) }
    var canGoForward: Bool { scope != .all && period.interval.end <= Date() }

    func step(_ direction: Int) {
        period = period.step(direction)
        anchor = period.interval.start
        load()
    }

    func today() {
        anchor = Date()
        period = Period(scope, containing: anchor, extent: extent)
        load()
    }

    func show(_ date: Date, as scope: Scope) {
        anchor = date
        if self.scope == scope {
            period = Period(scope, containing: date, extent: extent)
            load()
        } else {
            self.scope = scope
        }
    }

    private func dayChanged() {
        if Calendar.current.isDate(anchor, inSameDayAs: Date().addingTimeInterval(-86_400)) { today() } else { load() }
    }

    /// Reads what the window shows. Milliseconds: at most ~35 000 quarters for a year, a few hundred rows.
    func load() {
        power = Gauge.source()
        if store == nil {
            guard FileManager.default.fileExists(atPath: Paths.database.path) else {
                recording = false
                return
            }
            do {
                store = try Store(url: Paths.database, readOnly: true)
            } catch {
                problem = "\(error)"
                return
            }
        }
        guard let store else { return }
        do {
            if let (first, last) = try store.extent() {
                extent = DateInterval(start: Date(timeIntervalSince1970: TimeInterval(first)),
                                      end: Date(timeIntervalSince1970: TimeInterval(last + Quarter.length)))
                recording = true
            } else {
                extent = nil
            }
            var all = Tally()
            all.add(try store.total())
            allTime = all
            if scope == .all { period = Period(.all, containing: Date(), extent: extent) }
            let interval = period.interval
            let quarters = try store.quarters(from: Int64(interval.start.timeIntervalSince1970),
                                              to: Int64(interval.end.timeIntervalSince1970))
            series = Series(period: period, quarters: quarters)

            let since = Int64(Date().timeIntervalSince1970) - 3600
            let rows = try store.rows(since: since)
            live.sensorFactor = try store.calibration()?.factor ?? 1
            live.rows = rows
            recent = rows.filter { $0.kind == .measured && !$0.spread && $0.seconds > 0 }.map { row in
                Point(start: Date(timeIntervalSince1970: TimeInterval(row.start)),
                      end: Date(timeIntervalSince1970: TimeInterval(row.end)),
                      battery: Double(row.battery) / Double(row.seconds) / 1000,
                      adapter: Double(row.adapter) / Double(row.seconds) / 1000,
                      peak: Peaks(used: row.peak, battery: row.peakBattery, adapter: row.peakAdapter))
            }
            problem = nil
        } catch {
            problem = "\(error)"
            self.store = nil
        }
    }

    /// Deletes everything recorded (Settings). Opens the database for writing just for this.
    func deleteAll() throws {
        store = nil
        try Store(url: Paths.database).deleteAll()
        series = nil
        live.rows = []
        recent = []
        extent = nil
        load()
    }
}
