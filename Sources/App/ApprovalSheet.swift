import SwiftUI

/// The guided sheet for the recorder's approval in System Settings (`Approval`): numbered steps, a button that opens
/// the exact pane, and a check every second while it is open that starts the recorder and closes the sheet by itself
/// once it is allowed. Cancel closes it without.
struct ApprovalSheet: View {
    var recording: Recording
    var approval = Approval.recorder
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(approval.title).font(.title3.weight(.semibold))
            ForEach(Array(approval.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").monospacedDigit().fontWeight(.semibold)
                    Text(step).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(approval.waiting).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(approval.button) { recording.openLoginItems() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .task {
            // Only while the sheet is open: cancelled with it.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Approval.pollInterval))
                recording.refresh()
                if recording.state != .needsApproval {
                    recording.ensure()
                    dismiss()
                    return
                }
            }
        }
    }
}
