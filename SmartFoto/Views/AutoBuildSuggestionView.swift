import SwiftUI

/// Reviewable summary of an auto-build run. Lists how many photos were kept and
/// dropped (with reasons + thumbnails) and how many spreads will be generated,
/// then lets the user apply or cancel. Mirrors the structure of `SoftProofView`.
struct AutoBuildSuggestionView: View {

    let suggestion: AutoBuildSuggestion
    @Binding var document: SmartFotoDocument
    let onApply: () -> Void
    let onCancel: () -> Void

    private var interiorSpreadCount: Int {
        suggestion.plannedSpreads.filter { !$0.isCover }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Auto Build", systemImage: "sparkles")
                    .font(.headline)
                Spacer()
            }
            .padding(12)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summary

                    if !suggestion.dropped.isEmpty {
                        Text("Skipped \(suggestion.dropped.count) photo\(suggestion.dropped.count == 1 ? "" : "s")")
                            .font(.subheadline.bold())
                        ForEach(Array(suggestion.dropped.enumerated()), id: \.offset) { _, item in
                            droppedRow(assetID: item.assetID, reason: item.reason)
                        }
                    }
                }
                .padding(12)
            }

            Divider()
            HStack {
                Button("Cancel", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Build Book") { onApply() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
        }
        .frame(width: 460, height: 520)
    }

    private var summary: some View {
        HStack(spacing: 24) {
            stat(value: "\(suggestion.selected.count)", label: "Photos placed")
            stat(value: "\(interiorSpreadCount)", label: "Spreads")
            stat(value: "\(suggestion.dropped.count)", label: "Skipped")
        }
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func droppedRow(assetID: UUID, reason: String) -> some View {
        HStack(spacing: 10) {
            thumbnail(for: assetID)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 2) {
                Text(fileName(for: assetID)).font(.caption).lineLimit(1)
                Text(reason).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func thumbnail(for assetID: UUID) -> some View {
        if let asset = document.project.assets.first(where: { $0.id == assetID }),
           let data = document.pendingThumbnailData[asset.thumbnailRelativePath],
           let img = NSImage(data: data) {
            Image(nsImage: img).resizable().scaledToFill()
        } else {
            Rectangle().fill(Color.secondary.opacity(0.2))
        }
    }

    private func fileName(for assetID: UUID) -> String {
        document.project.assets.first(where: { $0.id == assetID })?.originalFileName ?? "Photo"
    }
}
