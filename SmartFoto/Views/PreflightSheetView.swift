import SwiftUI

// MARK: - PreflightSheetView
//
// Displays the list of preflight issues before export.
// Presents two actions: Cancel (abort export) and Export Anyway (proceed
// despite warnings or errors — useful when errors are page-count violations
// the user wishes to override, e.g. during testing).

struct PreflightSheetView: View {

    let issues: [PreflightIssue]

    /// Called when the user taps "Export Anyway".
    let onExport: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Preflight Issues")
                    .font(.headline)
            }
            .padding()

            Divider()

            // Issue list
            List(issues) { issue in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: iconName(for: issue.severity))
                        .foregroundStyle(iconColor(for: issue.severity))
                        .frame(width: 20)
                    Text(issue.message)
                        .font(.body)
                        .foregroundStyle(.primary)
                }
                .padding(.vertical, 4)
            }
            .frame(minHeight: 120, maxHeight: 400)

            Divider()

            // Actions
            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Export Anyway") {
                    dismiss()
                    onExport()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .frame(minWidth: 440)
    }

    // MARK: - Severity Styling

    private func iconName(for severity: PreflightIssue.Severity) -> String {
        switch severity {
        case .error:   return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info:    return "info.circle.fill"
        }
    }

    private func iconColor(for severity: PreflightIssue.Severity) -> Color {
        switch severity {
        case .error:   return .red
        case .warning: return .orange
        case .info:    return .secondary
        }
    }
}
