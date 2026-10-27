import SwiftUI

/// Reviewable summary of an auto-build run: the planned spreads, how many
/// photos were placed, and every skipped photo with its reason — a skipped
/// duplicate shows the photo it repeats. Ticking "Include" on skipped photos
/// keeps them: Build Book then re-plans with them (no new analysis).
struct AutoBuildSuggestionView: View {

    let suggestion: AutoBuildSuggestion
    @Binding var document: SmartFotoDocument
    /// Called with the skipped photos the user chose to include (may be empty).
    let onApply: (Set<UUID>) -> Void
    let onCancel: () -> Void

    @State private var included: Set<UUID> = []

    private var interiorSpreads: [Spread] { suggestion.plannedSpreads.filter { !$0.isCover } }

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
                    spreadStrip

                    if !suggestion.dropped.isEmpty {
                        HStack {
                            Text("Skipped \(suggestion.dropped.count) photo\(suggestion.dropped.count == 1 ? "" : "s")")
                                .font(.subheadline.bold())
                            Spacer()
                            Button(included.count == suggestion.dropped.count ? "Include None" : "Include All") {
                                included = included.count == suggestion.dropped.count
                                    ? [] : Set(suggestion.dropped.map(\.assetID))
                            }
                            .buttonStyle(.link)
                        }
                        ForEach(suggestion.dropped, id: \.assetID) { droppedRow($0) }
                    }
                }
                .padding(12)
            }

            Divider()
            HStack {
                Button("Cancel", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !included.isEmpty {
                    Text("+\(included.count) included")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Build Book") { onApply(included) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(12)
        }
        .frame(width: 520, height: 600)
    }

    private var summary: some View {
        HStack(spacing: 24) {
            stat(value: "\(suggestion.selected.count)", label: "Photos placed")
            stat(value: "\(interiorSpreads.count * 2)", label: "Pages")
            stat(value: "\(suggestion.dropped.count - included.count)", label: "Skipped")
        }
    }

    /// The planned book (cover first), small enough to scan at a glance.
    private var spreadStrip: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 8) {
                ForEach(suggestion.plannedSpreads) { spread in
                    HStack(spacing: 1) {
                        preview(spread.leftPage)
                        preview(spread.rightPage)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.secondary.opacity(0.3)))
                }
            }
            .padding(.vertical, 2)
        }
        .frame(height: 74)
    }

    private func preview(_ page: Page) -> some View {
        PagePreviewView(page: page, assets: document.project.assets, document: document)
            .frame(width: pageWidth(height: 70), height: 70)
    }

    private func pageWidth(height: CGFloat) -> CGFloat {
        let trim = document.project.spec.trimSize
        return trim.height > 0 ? height * trim.width / trim.height : height
    }

    private func stat(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title2.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func droppedRow(_ item: DroppedPhoto) -> some View {
        HStack(spacing: 10) {
            Toggle("Include", isOn: Binding(
                get: { included.contains(item.assetID) },
                set: { if $0 { included.insert(item.assetID) } else { included.remove(item.assetID) } }
            ))
            .labelsHidden()
            .help("Include this photo in the book")
            thumbnail(for: item.assetID)
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 4))
            if let keptID = item.duplicateOf {
                Image(systemName: "equal")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("Similar to the photo that was kept")
                thumbnail(for: keptID)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption2).foregroundStyle(.white, .green)
                            .padding(2)
                    }
            }
            VStack(alignment: .leading, spacing: 2) {
                // Camera file names share long prefixes; keep their distinct ends.
                Text(fileName(for: item.assetID)).font(.caption)
                    .lineLimit(1).truncationMode(.middle)
                Text(item.reason).font(.caption2).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                    .help(item.reason)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func thumbnail(for assetID: UUID) -> some View {
        if let asset = document.project.assets.first(where: { $0.id == assetID }),
           let img = AssetImageProvider.shared.image(for: asset, in: document) {
            Image(nsImage: img).resizable().scaledToFill()
        } else {
            Rectangle().fill(Color.secondary.opacity(0.2))
        }
    }

    private func fileName(for assetID: UUID) -> String {
        document.project.assets.first(where: { $0.id == assetID })?.originalFileName ?? "Photo"
    }
}
