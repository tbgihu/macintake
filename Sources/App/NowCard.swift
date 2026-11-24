import Charts
import SwiftUI

/// A rounded panel on the window's background, the one container style the window uses.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background.secondary, in: .rect(cornerRadius: 18))
            .overlay {
                RoundedRectangle(cornerRadius: 18).strokeBorder(.separator.opacity(0.5), lineWidth: 0.5)
            }
    }
}

/// A number with its unit set smaller, as a figure reads in a dashboard.
struct Figure: View {
    var parts: (value: String, unit: String)
    var size: CGFloat = 34
    var color: Color = .primary
    /// An estimate: set with "≈" before it.
    var approximate = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if approximate {
                Text("≈")
                    .font(.system(size: size * 0.7, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Text(parts.value)
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(parts.unit)
                .font(.system(size: size * 0.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(color)
    }
}

/// The live mean power over the last second, minute or hour: split by source, what went into the Mac and the
/// battery, and the last hour's chart.
struct NowCard: View {
    var model: Model
    var hasBattery: Bool

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Now").font(.headline)
                        Picker("Mean over", selection: Bindable(model.live).window) {
                            ForEach(Live.Window.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .menuStyle(.borderlessButton)
                        .labelsHidden()
                        .fixedSize()
                        .foregroundStyle(.secondary)
                        .help("Average the live figure over the last second, minute or hour")
                    }
                    if let power = model.live.power {
                        Figure(parts: Format.powerParts(milliwatts(power.value(model.source))), size: 40)
                        if power.unmeasured >= 60 {
                            Text("Excludes \(Format.duration(power.unmeasured)) asleep or off")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        if hasBattery && model.source == .all {
                            HStack(spacing: 14) {
                                Swatch(color: Palette.adapter, title: "From adapter", value: watts(power.fromAdapter))
                                if power.intoBattery >= 0.05 {
                                    Swatch(color: Palette.charging, title: "Into battery", value: watts(power.intoBattery))
                                } else {
                                    Swatch(color: Palette.battery, title: "From battery", value: watts(power.fromBattery))
                                }
                            }
                            .help("Where the power the Mac uses comes from: straight from the adapter, or out of the battery. While the battery charges, the adapter supplies all of it and Into battery is what it puts into the battery on top.")
                        }
                        if let wall = power.wall, power.input > 0 {
                            HStack(spacing: 6) {
                                Text("From wall").foregroundStyle(.secondary)
                                Text("≈ \(watts(wall))").monospacedDigit()
                            }
                            .font(.callout)
                            .help("What the adapter draws from the outlet, including its conversion loss and any charging, as macOS estimates it")
                        }
                    } else {
                        Text("Waiting for the first minute")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if let line = sourceLine {
                        Label(line, systemImage: model.power?.external == true ? "powerplug.portrait" : "battery.75percent")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                    }
                }
                .frame(minWidth: 250, alignment: .leading)

                LastHour(points: model.recent, source: model.source)
                    .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 170)
            }
        }
        .onAppear { model.live.start() }
        .onDisappear { model.live.stop() }
    }

    private func milliwatts(_ watts: Double) -> Int64 { Int64((watts * 1000).rounded()) }
    private func watts(_ watts: Double) -> String { Format.power(milliwatts(watts)) }

    /// "140W USB-C Power Adapter, battery 57 % and charging".
    private var sourceLine: String? {
        guard let power = model.power else { return nil }
        let adapter = power.external ? power.adapterName ?? power.adapterWatts.map { "\($0) W power adapter" } ?? "Power adapter" : nil
        guard let percent = power.percent else { return adapter }
        let battery = "battery \(percent) %" + (power.charging ? " and charging" : "")
        return adapter.map { "\($0), \(battery)" } ?? "On battery, \(percent) %"
    }
}

struct Swatch: View {
    var color: Color
    var title: String
    var value: String

    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

/// The last hour, minute by minute: mean power as stacked steps, the adapter below and the battery above, one
/// continuous shape per awake stretch so adjacent minutes join without seams. Time asleep stays empty. Hovering
/// reads a minute out.
struct LastHour: View {
    var points: [Model.Point]
    var source: Source

    // `State(initialValue:)` rather than the `@State` macro: the Command Line Tools ship no SwiftUI macro plugin.
    private let hoveredState = State<Date?>(initialValue: nil)
    private var hovered: Date? { hoveredState.wrappedValue }
    @Environment(\.snapshotHover) private var snapshotHover

    /// One corner of the step outline: a minute's values at its start or its end.
    /// Identified by its place in the outline: the end of one minute and the start of the next share a time and,
    /// on battery, an adapter value of 0, and marks that share an identity are dropped, leaving a slope for a step.
    private struct Step: Identifiable {
        var id: Int
        var time: Date
        var adapter: Double
        var battery: Double
        var segment: Int
        var total: Double { adapter + battery }
    }

    /// The minutes as step corners, a new segment wherever a gap of more than a few seconds separates them. Cut to
    /// `hour`: the chart doesn't clip its marks, so what lies outside it would be drawn over the rest of the card.
    private func steps(in hour: ClosedRange<Date>) -> [Step] {
        var steps: [Step] = []
        var segment = 0
        var previousEnd: Date?
        for point in points where point.end > hour.lowerBound && point.start < hour.upperBound {
            if let previousEnd, point.start.timeIntervalSince(previousEnd) > 5 { segment += 1 }
            let adapter = source == .battery ? 0 : point.adapter
            let battery = source == .adapter ? 0 : point.battery
            steps.append(Step(id: steps.count, time: max(point.start, hour.lowerBound), adapter: adapter, battery: battery,
                              segment: segment))
            steps.append(Step(id: steps.count, time: min(point.end, hour.upperBound), adapter: adapter, battery: battery,
                              segment: segment))
            previousEnd = point.end
        }
        return steps
    }

    /// Ticks on the quarter hours of the last hour, as a clock reads.
    private func quarterHours(in hour: ClosedRange<Date>) -> [Date] {
        let first = hour.lowerBound.timeIntervalSince1970 / 900, last = hour.upperBound.timeIntervalSince1970 / 900
        return (Int(first.rounded(.up))...Int(last)).map { Date(timeIntervalSince1970: Double($0) * 900) }
    }

    private var hoveredPoint: Model.Point? {
        guard let hovered else { return nil }
        return points.first { $0.start <= hovered && hovered < $0.end }
    }

    /// The middle of the part of `point` inside `hour`, where its hover rule stands.
    private func middle(of point: Model.Point, in hour: ClosedRange<Date>) -> Date {
        let start = max(point.start, hour.lowerBound), end = max(min(point.end, hour.upperBound), start)
        return start.addingTimeInterval(end.timeIntervalSince(start) / 2)
    }

    var body: some View {
        let now = Date()
        let hour = now.addingTimeInterval(-3600)...now
        let steps = steps(in: hour)
        VStack(alignment: .leading, spacing: 14) {
            Text("Last hour").font(.subheadline).foregroundStyle(.secondary)
            Chart {
                ForEach(steps) { step in
                    if source != .battery {
                        AreaMark(x: .value("Time", step.time), yStart: .value("Watts", 0),
                                 yEnd: .value("Watts", step.adapter), series: .value("Part", "adapter \(step.segment)"))
                            .foregroundStyle(Palette.adapter.opacity(0.85).gradient)
                            .interpolationMethod(.linear)
                    }
                    if source != .adapter {
                        AreaMark(x: .value("Time", step.time), yStart: .value("Watts", step.adapter),
                                 yEnd: .value("Watts", step.total), series: .value("Part", "battery \(step.segment)"))
                            .foregroundStyle(Palette.battery.opacity(0.9).gradient)
                            .interpolationMethod(.linear)
                    }
                    LineMark(x: .value("Time", step.time), y: .value("Watts", step.total),
                             series: .value("Part", "outline \(step.segment)"))
                        .foregroundStyle(source == .adapter ? Palette.adapter : source == .battery ? Palette.battery : .primary.opacity(0.55))
                        .lineStyle(StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
                if let point = hoveredPoint {
                    let middle = middle(of: point, in: hour)
                    PointMark(x: .value("Time", middle), y: .value("Watts", value(point)))
                        .foregroundStyle(.primary)
                        .symbolSize(28)
                    HoverRule(x: .value("Time", middle)) {
                        MinuteReadout(point: point, value: value(point), peak: peak(point))
                    }
                }
            }
            .chartXScale(domain: hour)
            .chartYScale(domain: .automatic(includesZero: true))
            .chartOverlay { PointerLayer(proxy: $0, hovered: hoveredState.projectedValue, tap: nil) }
            .animation(.hover, value: hoveredPoint?.start)
            .chartXAxis {
                AxisMarks(values: quarterHours(in: hour)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                    AxisValueLabel(format: .dateTime.hour().minute())
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel { if let w = value.as(Double.self) { Text("\(Format.axis(w)) W") } }
                }
            }
            .overlay {
                if points.isEmpty {
                    Text("No measured minutes in the last hour").font(.callout).foregroundStyle(.tertiary)
                }
            }
        }
        .onAppear { if snapshotHover { hoveredState.wrappedValue = points.last?.middle } }
    }

    /// The minute's highest second from the source shown, mW.
    private func peak(_ point: Model.Point) -> Int64 {
        switch source {
        case .all: point.peak.used
        case .battery: point.peak.battery
        case .adapter: point.peak.adapter
        }
    }

    private func value(_ point: Model.Point) -> Double {
        switch source {
        case .all: point.adapter + point.battery
        case .battery: point.battery
        case .adapter: point.adapter
        }
    }
}

extension Model.Point {
    var middle: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
}

/// One minute of the last hour, on hover: its time, mean power and highest second, on one line to stay clear of
/// the plot.
private struct MinuteReadout: View {
    var point: Model.Point
    var value: Double
    var peak: Int64

    var body: some View {
        HoverPanel {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(point.start.formatted(.dateTime.hour().minute())) to \(point.end.formatted(.dateTime.hour().minute()))")
                    .foregroundStyle(.secondary)
                Text("avg \(Format.power(Int64((value * 1000).rounded())))")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                if peak > 0 {
                    Text("max \(Format.power(peak))").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .font(.callout)
        }
    }
}
