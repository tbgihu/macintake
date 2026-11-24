import Charts
import SwiftUI

/// The period's chart: a bar per hour, day or month, stacked by source, the estimate faint on top. Hovering a bar
/// fades the others and shows its figures above the plot; clicking one opens it (a month's day, a year's month).
struct ChartCard: View {
    @Bindable var model: Model
    var series: Series
    var hasBattery: Bool

    // `State(initialValue:)` rather than the `@State` macro: the Command Line Tools ship no SwiftUI macro plugin.
    private let hoveredState = State<Date?>(initialValue: nil)
    private var hovered: Date? { hoveredState.wrappedValue }
    @Environment(\.snapshotHover) private var snapshotHover

    private var scope: Scope { series.period.scope }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    legend
                    Spacer()
                    Picker("Show", selection: $model.metric) {
                        ForEach(Model.Metric.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Energy per bar, or the mean power while the Mac was awake (⇧⌘P)")
                }
                chart
                    .frame(minHeight: 300)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            if hasBattery && model.source != .battery {
                Swatch(color: Palette.adapter, title: "From adapter", value: "")
            } else if !hasBattery {
                Swatch(color: Palette.adapter, title: "Used", value: "")
            }
            if hasBattery && model.source != .adapter {
                Swatch(color: Palette.battery, title: "From battery", value: "")
                if model.metric == .energy && series.total.estimated > 0 {
                    Swatch(color: Palette.estimated, title: "Asleep, estimated", value: "")
                }
            }
            if series.total.gapSeconds >= 60 {
                Swatch(color: Palette.unmeasured, title: "Asleep or off", value: "")
            }
        }
    }

    /// Behind each bar, a band as dark as the share of its time the Mac was asleep or off.
    private var bands: [(interval: DateInterval, share: Double)] {
        series.bars.compactMap { bar in
            guard bar.tally.gapSeconds >= 60 else { return nil }
            return (bar.interval, min(Double(bar.tally.gapSeconds) / bar.interval.duration, 1))
        }
    }

    /// A bar's stacked parts, in Wh or W.
    private struct Part: Identifiable {
        var start: Date
        var layer: Int
        var value: Double
        var id: String { "\(start.timeIntervalSince1970)-\(layer)" }
    }

    private var parts: [Part] {
        var parts: [Part] = []
        for bar in series.bars {
            let t = bar.tally
            let divisor: Double
            switch model.metric {
            case .energy: divisor = 3_600_000                      // mJ → Wh
            case .power:
                guard t.measuredSeconds > 0 else { continue }
                divisor = Double(t.measuredSeconds) * 1000          // mJ / s → W
            }
            if model.source != .battery { parts.append(Part(start: bar.interval.start, layer: 0, value: Double(t.adapter) / divisor)) }
            if model.source != .adapter { parts.append(Part(start: bar.interval.start, layer: 1, value: Double(t.battery) / divisor)) }
            if model.metric == .energy, model.source != .adapter, t.estimated > 0 {
                parts.append(Part(start: bar.interval.start, layer: 2, value: Double(t.estimated) / divisor))
            }
        }
        return parts
    }

    private var unitLabel: String { model.metric == .energy ? "Wh" : "W" }

    private var chart: some View {
        Chart {
            ForEach(bands, id: \.interval.start) { band in
                RectangleMark(xStart: .value("Start", band.interval.start), xEnd: .value("End", band.interval.end))
                    .foregroundStyle(Palette.unmeasured.opacity(0.25 + 0.75 * band.share))
            }
            ForEach(parts) { part in
                BarMark(x: .value("Time", part.start, unit: scope.unit),
                        y: .value(unitLabel, part.value),
                        width: .ratio(scope == .day ? 0.78 : 0.68))
                    .foregroundStyle(style(part.layer))
                    .cornerRadius(scope == .all ? 2 : 3)
                    .opacity(hoveredStart == nil || hoveredStart == part.start ? 1 : 0.45)
            }
            if let bar = hoveredBar {
                HoverRule(x: .value("Time", bar.interval.start, unit: scope.unit)) {
                    Tooltip(bar: bar, scope: scope, source: model.source, metric: model.metric, hasBattery: hasBattery)
                }
            }
        }
        .chartXScale(domain: series.period.interval.start...series.period.interval.end)
        .chartXAxis { xAxis }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(model.metric == .energy ? energyLabel(v) : "\(Format.axis(v)) W")
                    }
                }
            }
        }
        .chartOverlay { PointerLayer(proxy: $0, hovered: hoveredState.projectedValue, tap: open) }
        .animation(.hover, value: hoveredStart)
        .onAppear { if snapshotHover { hoveredState.wrappedValue = tallest?.interval.start } }
        .animation(.snappy(duration: 0.25), value: model.source)
        .animation(.snappy(duration: 0.25), value: model.metric)
    }

    /// Wh, or kWh once the axis reaches it.
    private func energyLabel(_ wh: Double) -> String {
        wh >= 1000 ? "\(Format.axis(wh / 1000)) kWh" : "\(Format.axis(wh)) Wh"
    }

    private func style(_ layer: Int) -> AnyShapeStyle {
        switch layer {
        case 0: AnyShapeStyle(Palette.adapter.gradient)
        case 1: AnyShapeStyle(Palette.battery.gradient)
        default: AnyShapeStyle(Palette.estimated)
        }
    }

    /// The bar under the pointer, if it holds anything to show.
    private var hoveredBar: Series.Bar? {
        guard let hovered else { return nil }
        return series.bars.first { $0.interval.contains(hovered) && $0.interval.end != hovered && !$0.tally.isEmpty }
    }

    private var hoveredStart: Date? { hoveredBar?.interval.start }

    /// The bar with the most in it, for `--hover` snapshots.
    private var tallest: Series.Bar? {
        series.bars.max { $0.tally.measured(model.source) < $1.tally.measured(model.source) }
    }

    @AxisContentBuilder private var xAxis: some AxisContent {
        switch scope {
        case .day:
            AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                AxisValueLabel(format: .dateTime.hour(), centered: false)
            }
        case .week:
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
            }
        case .month:
            AxisMarks(values: .stride(by: .day, count: 5)) { _ in
                AxisValueLabel(format: .dateTime.day(), centered: true)
            }
        case .year:
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
            }
        case .all:
            AxisMarks(values: .automatic(desiredCount: 8)) { _ in
                AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits))
            }
        }
    }

    /// Clicking a bar opens what it stands for: a week's or month's day, a year's or everything's month.
    private func open(at date: Date) {
        guard let bar = series.bars.first(where: { $0.interval.contains(date) }), !bar.tally.isEmpty else { return }
        switch scope {
        case .week, .month: model.show(bar.interval.start, as: .day)
        case .year, .all: model.show(bar.interval.start, as: .month)
        case .day: break
        }
    }
}

/// A bar's figures, on hover.
private struct Tooltip: View {
    var bar: Series.Bar
    var scope: Scope
    var source: Source
    var metric: Model.Metric
    var hasBattery: Bool

    var body: some View {
        let t = bar.tally
        HoverPanel {
            VStack(alignment: .leading, spacing: 5) {
                Text(PeriodTitle.bar(bar.interval, scope: scope)).font(.headline)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
                    row("Used", Format.energy(t.measured(source)), bold: true)
                    if hasBattery && source == .all {
                        row("From adapter", Format.energy(t.adapter), color: Palette.adapter)
                        row("From battery", Format.energy(t.battery), color: Palette.battery)
                    }
                    if t.estimated(source) > 0 {
                        row("Asleep, estimated", "+ \(Format.energy(t.estimated(source)))", color: Palette.estimated)
                    }
                    if let power = t.power(source) {
                        row("Average while awake", Format.power(power), bold: metric == .power)
                    }
                    if metric == .power, let peak = t.peak(source) {
                        row("Max", Format.power(peak))
                    }
                    if source != .battery, let wall = t.wall, wall > 0 {
                        row("From wall", "≈ \(Format.energy(wall))")
                    }
                    if hasBattery && source != .battery && t.charge > 0 {
                        row("Into battery", Format.energy(t.charge), color: Palette.charging)
                    }
                    if t.gapSeconds >= 60 {
                        row("Not measured", Format.duration(t.gapSeconds))
                    }
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder private func row(_ title: String, _ value: String, color: Color? = nil, bold: Bool = false) -> some View {
        GridRow {
            HStack(spacing: 5) {
                if let color { RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8) }
                Text(title).foregroundStyle(.secondary)
            }
            Text(value).monospacedDigit().fontWeight(bold ? .semibold : .regular).gridColumnAlignment(.trailing)
        }
    }
}
