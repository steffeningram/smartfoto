import AppKit
import SwiftUI

// MARK: - SoftProofView

/// A pre-export review of print-quality issues (a "soft proof"): low-resolution
/// photos, text outside the safe margin, page-count/cover problems. Issues are
/// grouped by page and low-DPI rows show a thumbnail of the offending photo so the
/// user can fix it before sending to print. Replaces the old plain preflight list.
///
/// Reachable both as the pre-export gate and on demand from the toolbar.
struct SoftProofView: View {

    let issues: [PreflightIssue]
    let document: SmartFotoDocument
    /// Called when the user chooses to proceed with export anyway.
    let onExport: () -> Void

    @Environment(\.dismiss) private var dismiss

    // MARK: - Grouping

    private struct Group: Identifiable {
        let id: String
        let title: String
        let sortKey: Int
        let issues: [PreflightIssue]
    }

    private var groups: [Group] {
        let byPage = Dictionary(grouping: issues) { $0.pageIndex }
        return byPage.map { pageIndex, items in
            if let p = pageIndex {
                return Group(id: "page-\(p)", title: "Page \(p)", sortKey: p, issues: items)
            } else {
                return Group(id: "document", title: "Document", sortKey: Int.max, issues: items)
            }
        }
        .sorted { $0.sortKey < $1.sortKey }
    }

    private var errorCount: Int { issues.filter { $0.severity == .error }.count }
    private var warningCount: Int { issues.filter { $0.severity == .warning }.count }

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            if issues.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(groups) { group in
                        Section(group.title) {
                            ForEach(group.issues) { issue in
                                issueRow(issue)
                            }
                        }
                    }
                }
                .frame(minHeight: 220, maxHeight: 460)
            }

            Divider()
            actions
        }
        .frame(minWidth: 480)
    }

    // MARK: - Subviews

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: issues.isEmpty ? "checkmark.seal.fill" : "doc.text.magnifyingglass")
                .foregroundStyle(issues.isEmpty ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Soft Proof")
                    .font(.headline)
                if !issues.isEmpty {
                    Text(summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding()
    }

    private var summary: String {
        var parts: [String] = []
        if errorCount > 0 { parts.append("\(errorCount) error\(errorCount == 1 ? "" : "s")") }
        if warningCount > 0 { parts.append("\(warningCount) warning\(warningCount == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.green)
            Text("No print-quality issues found")
                .font(.title3)
            Text("All photos are at sufficient resolution and within the safe margins.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
    }

    private func issueRow(_ issue: PreflightIssue) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if let thumb = thumbnail(for: issue.assetID) {
                Image(nsImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: icon(for: issue.severity))
                    .foregroundStyle(color(for: issue.severity))
                    .frame(width: 44)
            }
            Text(issue.message)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private var actions: some View {
        HStack {
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(issues.contains { $0.severity == .error } ? "Export Anyway" : "Export") {
                dismiss()
                onExport()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }

    // MARK: - Helpers

    private func thumbnail(for assetID: UUID?) -> NSImage? {
        guard let assetID,
              let asset = document.project.assets.first(where: { $0.id == assetID }),
              let data = document.pendingThumbnailData[asset.thumbnailRelativePath]
        else { return nil }
        return NSImage(data: data)
    }

    private func icon(for severity: PreflightIssue.Severity) -> String {
        switch severity {
        case .error:   return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info:    return "info.circle.fill"
        }
    }

    private func color(for severity: PreflightIssue.Severity) -> Color {
        switch severity {
        case .error:   return .red
        case .warning: return .orange
        case .info:    return .secondary
        }
    }
}
