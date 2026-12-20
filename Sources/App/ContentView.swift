import SwiftUI

/// The window: the live power, then the period's header (back and forth, Day to All), its totals and its chart. The
/// toolbar picks the source (All, Battery, Power Adapter), which applies to both.
struct ContentView: View {
    @Bindable var model: Model
    var recording: Recording

    private var hasBattery: Bool { model.power?.hasBattery ?? true }
    // `State(initialValue:)` rather than the `@State` macro: the Command Line Tools ship no SwiftUI macro plugin.
    private let guidingState = State(initialValue: false)
    private let guidedState = State(initialValue: false)

    var body: some View {
        Group {
            if !model.recording && model.series == nil {
                Waiting(recording: recording, guide: guide)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if recording.state != .running { RecorderBanner(recording: recording, guide: guide) }
                        NowCard(model: model, hasBattery: hasBattery)
                        PeriodBar(model: model)
                            .padding(.top, 6)
                        if let series = model.series {
                            Summary(series: series, source: model.source, hasBattery: hasBattery)
                            ChartCard(model: model, series: series, hasBattery: hasBattery)
                        }
                        if let since = model.extent?.start, !model.allTime.isEmpty {
                            AllTime(total: model.allTime, since: since, hasBattery: hasBattery)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                    .frame(maxWidth: 1180)
                    .frame(maxWidth: .infinity)
                }
                .scrollEdgeEffectStyle(.soft, for: .top)
            }
        }
        .navigationTitle("Macintake")
        .toolbar { toolbar }
        .background(.background)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            recording.refresh()
            model.load()
        }
        .sheet(isPresented: guidingState.projectedValue) { ApprovalSheet(recording: recording) }
        .onChange(of: recording.state, initial: true) { _, state in
            // Once a launch, the sheet opens by itself when the recorder waits for approval.
            if state == .needsApproval, !guidedState.wrappedValue { guide() }
        }
    }

    private func guide() {
        guidedState.wrappedValue = true
        guidingState.wrappedValue = true
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if hasBattery {
            ToolbarItem(placement: .primaryAction) {
                Picker("Source", selection: $model.source) {
                    Label("All", systemImage: "bolt.fill").tag(Source.all)
                    Label("From Battery", systemImage: "battery.75percent").tag(Source.battery)
                    Label("From Adapter", systemImage: "powerplug.portrait.fill").tag(Source.adapter)
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleOnly)
                .labelsHidden()
                .fixedSize()
                .help("What the Mac used: all of it, or what came from the battery or straight from the adapter")
            }
        }
    }

}

/// The period the totals and chart below show: back and forth, back to the current one, its name, and Day to All. It
/// sits under the live figure, which is always now, so the controls read as belonging to what follows them.
private struct PeriodBar: View {
    @Bindable var model: Model

    var body: some View {
        HStack(spacing: 12) {
            ControlGroup {
                Button("Previous", systemImage: "chevron.backward") { model.step(-1) }
                    .disabled(!model.canGoBack)
                    .help("Previous \(model.scope.title.lowercased()) (⌘←)")
                Button("Next", systemImage: "chevron.forward") { model.step(1) }
                    .disabled(!model.canGoForward)
                    .help("Next \(model.scope.title.lowercased()) (⌘→)")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            Button("Today") { model.today() }
                .disabled(model.isCurrent)
                .help("Go to the current \(model.scope.title.lowercased()) (⌘T)")
            Text(PeriodTitle.title(model.period))
                .font(.title2.weight(.semibold))
                .lineLimit(1)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.25), value: model.period.interval.start)
            Spacer(minLength: 12)
            Picker("Period", selection: $model.scope) {
                ForEach(Scope.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
        .controlSize(.large)
    }
}

/// Before the first minute is recorded.
private struct Waiting: View {
    var recording: Recording
    var guide: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Recording Starts Now", systemImage: "bolt.badge.clock")
        } description: {
            switch recording.state {
            case .running:
                Text("Macintake records what this Mac uses in the background, open or not. The first minute appears in about a minute.")
            case .needsApproval:
                Text("Allow Macintake in Login Items to record in the background.")
            case .off, .failed:
                Text("The background recorder isn’t running.")
            }
        } actions: {
            if recording.state == .needsApproval {
                Button("Allow in System Settings…", action: guide)
                    .buttonStyle(.glassProminent)
            }
        }
    }
}

/// When the recorder is off, no new data comes in: said once, at the top, with the way to fix it.
private struct RecorderBanner: View {
    var recording: Recording
    var guide: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Palette.warning)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text("Not recording").font(.headline)
                switch recording.state {
                case .needsApproval:
                    Text("Macintake’s recorder is turned off in Login Items. Turn it on to keep recording.")
                case .failed(let message):
                    Text(message)
                default:
                    Text("The background recorder isn’t running.")
                }
            }
            .font(.callout)
            Spacer()
            if recording.state == .needsApproval {
                Button("Allow in System Settings…", action: guide)
            } else {
                Button("Try Again") { recording.ensure() }
            }
        }
        .foregroundStyle(.primary)
        .padding(14)
        .background(Palette.warning.opacity(Banner.tint), in: .rect(cornerRadius: 14))
    }
}

enum PeriodTitle {
    static func title(_ period: Period, calendar: Calendar = .current) -> String {
        let start = period.interval.start
        let thisYear = calendar.isDate(start, equalTo: Date(), toGranularity: .year)
        switch period.scope {
        case .day:
            if calendar.isDateInToday(start) { return "Today" }
            if calendar.isDateInYesterday(start) { return "Yesterday" }
            return start.formatted(thisYear ? .dateTime.weekday(.wide).day().month(.wide)
                                            : .dateTime.weekday(.wide).day().month(.wide).year())
        case .week:
            if period.interval.contains(Date()) { return "This Week" }
            let last = period.interval.end.addingTimeInterval(-1)
            return (start..<last).formatted(.interval.day().month(.abbreviated).year())
        case .month:
            return start.formatted(thisYear ? .dateTime.month(.wide) : .dateTime.month(.wide).year())
        case .year:
            return start.formatted(.dateTime.year())
        case .all:
            return "All Time"
        }
    }

    /// A bar's time, for its tooltip: "14:00 to 15:00", "Tuesday 17 November", "November 2026".
    static func bar(_ interval: DateInterval, scope: Scope) -> String {
        switch scope.unit {
        case .hour:
            return "\(interval.start.formatted(.dateTime.hour().minute())) to \(interval.end.formatted(.dateTime.hour().minute()))"
        case .day:
            return interval.start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        default:
            return interval.start.formatted(.dateTime.month(.wide).year())
        }
    }
}
