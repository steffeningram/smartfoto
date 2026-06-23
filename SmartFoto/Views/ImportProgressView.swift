import SwiftUI

// MARK: - ImportProgressView

/// Modal shown while photos are imported and analysed on a background thread, so
/// the window no longer freezes for large imports. Shows a determinate
/// per-photo progress bar.
struct ImportProgressView: View {

    /// Photos imported & analysed so far.
    let completed: Int
    /// Total photos to import.
    let total: Int

    private var fraction: Double {
        total > 0 ? min(1.0, Double(completed) / Double(total)) : 0
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Importing & analysing photos…")
                .font(.headline)

            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .frame(width: 280)

            Text(label)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(minWidth: 340)
    }

    private var label: String {
        guard total > 0, completed > 0 else { return "Preparing…" }
        return "Photo \(completed) of \(total)"
    }
}
