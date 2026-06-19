import SwiftUI
import UniformTypeIdentifiers

/// The sidebar panel that displays imported photo assets and provides
/// an "Import Photos…" button to add more.
///
/// Assets are shown as a grid of thumbnails. Thumbnail data is stored in
/// `document.pendingThumbnailData` keyed by `Asset.thumbnailRelativePath`.
///
/// // TODO: M4 — assets will be droppable onto SpreadCanvasView frames
struct PhotoTrayView: View {

    @Binding var document: SmartFotoDocument

    @State private var isImporting = false
    /// Photos the user has selected (click to toggle). Dragging any selected photo
    /// drags the whole selection, so several can be dropped onto a page at once.
    @State private var selection: Set<UUID> = []

    private let columns = [
        GridItem(.adaptive(minimum: 72, maximum: 120), spacing: 8)
    ]

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Header / import button
            HStack {
                Text("Photos")
                    .font(.headline)
                Spacer()
                Button {
                    isImporting = true
                } label: {
                    Label("Import Photos…", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .help("Import Photos…")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if document.project.assets.isEmpty {
                emptyState
            } else {
                assetGrid
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result: result)
        }
    }

    // MARK: - Subviews

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("Import photos to get started")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Import Photos…") {
                isImporting = true
            }
            .buttonStyle(.borderedProminent)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private var assetGrid: some View {
        VStack(spacing: 0) {
            if selection.count > 1 {
                Text("\(selection.count) selected — drag onto a page")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12))
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(document.project.assets) { asset in
                        AssetThumbnailView(
                            asset: asset,
                            document: $document,
                            isSelected: selection.contains(asset.id),
                            dragPayload: dragPayload(for: asset)
                        )
                        .onTapGesture { toggleSelection(asset.id) }
                    }
                }
                .padding(8)
            }
        }
    }

    /// The drag payload for an asset: if it's part of a multi-selection, carry the
    /// whole selection so dropping places them all at once.
    private func dragPayload(for asset: Asset) -> String {
        if selection.contains(asset.id) && selection.count > 1 {
            return PhotoDragItem.tray(Array(selection)).encoded
        }
        return PhotoDragItem.tray([asset.id]).encoded
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    // MARK: - Import Handling

    private func handleImport(result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        let importResult = AssetImporter.importAssets(from: urls)
        document.project.assets.append(contentsOf: importResult.assets)
        document.pendingAssetData.merge(importResult.assetData) { _, new in new }
        document.pendingThumbnailData.merge(importResult.thumbnailData) { _, new in new }
    }
}

// MARK: - AssetThumbnailView

struct AssetThumbnailView: View {
    let asset: Asset
    @Binding var document: SmartFotoDocument
    var isSelected: Bool = false
    var dragPayload: String = ""

    var thumbnail: NSImage? {
        guard let data = document.pendingThumbnailData[asset.thumbnailRelativePath] else { return nil }
        return NSImage(data: data)
    }

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let img = thumbnail {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(Color.secondary.opacity(0.2))
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 80, height: 80)
            .clipped()
            .cornerRadius(4)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.accentColor, lineWidth: isSelected ? 3 : 0)
            )
            // Dragging carries this photo (or, if it's part of a multi-selection,
            // the whole selection) and shows the thumbnail under the cursor.
            .draggable(dragPayload.isEmpty ? PhotoDragItem.tray([asset.id]).encoded : dragPayload) {
                Group {
                    if let img = thumbnail {
                        Image(nsImage: img).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.3))
                    }
                }
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            Text(asset.originalFileName)
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
        }
    }
}
