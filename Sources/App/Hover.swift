import Charts
import SwiftUI

/// How both charts show what the pointer is over: a rule through it, and its readout above the plot, where it never
/// covers the marks however tall they are. Moving along the chart slides both with the same short animation.
struct HoverRule<Readout: View>: ChartContent {
    var x: PlottableValue<Date>
    var readout: Readout

    init(x: PlottableValue<Date>, @ViewBuilder readout: () -> Readout) {
        self.x = x
        self.readout = readout()
    }

    var body: some ChartContent {
        RuleMark(x: x)
            .foregroundStyle(.secondary.opacity(0.6))
            .lineStyle(StrokeStyle(lineWidth: 1))
            .annotation(position: .top, alignment: .center, spacing: 6,
                        overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                readout
            }
    }
}

/// A clear layer over a chart that follows the pointer: `hovered` is the time under it while it is over the plot, and
/// a click there calls `tap` with that time. One layer for both, rather than the chart's own selection, which a
/// layer above it (for clicks) keeps from seeing the pointer.
struct PointerLayer: View {
    var proxy: ChartProxy
    var hovered: Binding<Date?>
    var tap: ((Date) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            Rectangle().fill(.clear).contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location): hovered.wrappedValue = date(at: location, in: geometry)
                    case .ended: hovered.wrappedValue = nil
                    }
                }
                .onTapGesture { location in
                    if let tap, let date = date(at: location, in: geometry) { tap(date) }
                }
        }
    }

    /// The time at `location`, if it is over the plot.
    private func date(at location: CGPoint, in geometry: GeometryProxy) -> Date? {
        guard let plot = proxy.plotFrame.map({ geometry[$0] }), plot.contains(location) else { return nil }
        return proxy.value(atX: location.x - plot.origin.x)
    }
}

/// The panel a hover readout sits in, the same in both charts.
struct HoverPanel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator, lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

extension Animation {
    /// The rule and readout following the pointer.
    static let hover = Animation.snappy(duration: 0.18)
}

/// Debug snapshots only (`--hover`): each chart shows a readout as if hovered, its tallest bar or latest minute.
/// A plain key rather than `@Entry`: the Command Line Tools ship no SwiftUI macro plugin.
private struct SnapshotHoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var snapshotHover: Bool {
        get { self[SnapshotHoverKey.self] }
        set { self[SnapshotHoverKey.self] = newValue }
    }
}
