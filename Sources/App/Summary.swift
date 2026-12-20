import SwiftUI

/// The period's totals: what the Mac used (from the chosen source), what was estimated, what the outlet supplied, and
/// what nobody measured.
struct Summary: View {
    var series: Series
    var source: Source
    var hasBattery: Bool

    private var total: Tally { series.total }

    var body: some View {
        Card {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 0) { tiles }
                VStack(alignment: .leading, spacing: 16) { tiles }
            }
        }
    }

    @ViewBuilder private var tiles: some View {
        Tile(title: used) {
            Figure(parts: Format.energyParts(total.measured(source)), color: .primary)
        } detail: {
            if hasBattery && source == .all {
                HStack(spacing: 12) {
                    Swatch(color: Palette.adapter, title: "From adapter", value: Format.energy(total.adapter))
                    Swatch(color: Palette.battery, title: "From battery", value: Format.energy(total.battery))
                }
            }
            if let power = total.power(source) {
                Text("\(Format.power(power)) average while awake").foregroundStyle(.secondary)
            }
        }
        .frame(minWidth: 280, alignment: .leading)
        if total.estimated(source) > 0 {
            divider
            Tile(title: "Asleep on battery") {
                Figure(parts: Format.energyParts(total.estimated(source)), size: 24)
            } detail: {
                Text("Estimated from the battery charge").foregroundStyle(.secondary)
            }
            .help("The Mac does not measure its power while asleep. On battery, the drop in its charge across the sleep, less what was measured, is what sleeping used.")
        }
        if source != .battery, let wall = total.wall, wall > 0 {
            divider
            Tile(title: "From wall") {
                Figure(parts: Format.energyParts(wall), size: 24, approximate: true)
            } detail: {
                Text(hasBattery ? "With the adapter’s loss" : "With the power supply’s loss").foregroundStyle(.secondary)
                if hasBattery && total.charge > 0 {
                    Text("\(Format.energy(total.charge)) of it charged the battery").foregroundStyle(.secondary)
                }
            }
            .help("What the outlet supplied, as macOS estimates it: what the Mac used from it, what charged the battery, and what the power supply lost converting it. What you pay for.")
        } else if source != .battery, hasBattery, total.charge > 0 {
            divider
            Tile(title: "Into battery") {
                Figure(parts: Format.energyParts(total.charge), size: 24)
            } detail: {
                Text("Counted as used when the battery gives it back").foregroundStyle(.secondary)
            }
        }
        if total.gapSeconds >= 60 {
            divider
            Tile(title: "Not measured") {
                Text(Format.duration(total.gapSeconds))
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
            } detail: {
                Text("Asleep or switched off").foregroundStyle(.secondary)
            }
            .help("The Mac does not measure its power while asleep or off. On battery, the battery charge shows what sleeping used; on the adapter it is unknown.")
        }
    }

    private var used: String {
        switch source {
        case .all: "Used"
        case .battery: "Used from battery"
        case .adapter: hasBattery ? "Used from power adapter" : "Used"
        }
    }

    private var divider: some View {
        Divider().padding(.horizontal, 20).frame(maxHeight: 64)
    }
}

private struct Tile<Value: View, Detail: View>: View {
    var title: String
    @ViewBuilder var value: Value
    @ViewBuilder var detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            value
            VStack(alignment: .leading, spacing: 2) { detail }.font(.callout).lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Everything recorded since the first minute, at the foot of the page: quieter than the period's totals, and
/// labelled with its start so it reads apart from the period's.
struct AllTime: View {
    /// Picks the comparison, a new one each time Macintake opens.
    private static let seed = UInt64.random(in: .min ... .max)

    var total: Tally
    var since: Date
    var hasBattery: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("All Time").font(.headline)
            Text("Since \(since.formatted(date: .long, time: .shortened))")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 18) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Used").foregroundStyle(.secondary)
                    Text(Format.energy(total.measured(.all))).fontWeight(.semibold).monospacedDigit()
                }
                if hasBattery {
                    Swatch(color: Palette.adapter, title: "From adapter", value: Format.energy(total.adapter))
                    Swatch(color: Palette.battery, title: "From battery", value: Format.energy(total.battery))
                }
                if total.estimated > 0 {
                    Swatch(color: Palette.estimated, title: "Asleep, estimated", value: Format.energy(total.estimated))
                }
                if let wall = total.wall, total.cable > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text("From wall").foregroundStyle(.secondary)
                        Text("≈ \(Format.energy(wall))").monospacedDigit()
                    }
                }
            }
            .font(.callout)
            .padding(.top, 4)
            let used = total.measured(.all)
            if let comparison = Comparison.pick(used, seed: Self.seed) {
                Text("About as much energy as \(comparison.text(used))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .help("A typical figure, not a measurement.")
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
