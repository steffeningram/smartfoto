import SwiftUI

// MARK: - ExportProgressView

/// Modal shown while a PDF export runs on a background thread, so the window no
/// longer appears frozen. Shows a determinate per-page progress bar.
struct ExportProgressView: View {

    /// Pages rendered so far.
    let completed: Int
    /// Total interior pages to render.
    let total: Int

    private var fraction: Double {
        total > 0 ? min(1.0, Double(completed) / Double(total)) : 0
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Exporting PDF…")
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
        if completed >= total, total > 0 {
            return "Finishing cover…"
        }
        return "Page \(max(completed, 1)) of \(total)"
    }
}
