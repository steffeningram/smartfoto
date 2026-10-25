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

    @EnvironmentObject private var editor: DocumentEditor

    @State private var isImporting = false
    /// Photos the user has selected (click to toggle). Dragging any selected photo
    /// drags the whole selection, so several can be dropped onto a page at once.
    @State private var selection: Set<UUID> = []

    /// How the tray orders its thumbnails (display only — the document's asset
    /// order is untouched). Remembered across launches.
    @AppStorage("photoTraySortOrder") private var sortOrder: TraySortOrder = .importOrder

    /// True while a placed photo is dragged over the tray (removal target).
    @State private var isRemoveTargeted = false

    /// Drives the import-progress sheet while photos are imported & analysed
    /// off the main thread (so large imports no longer freeze the window).
    @State private var isImportingPhotos = false
    @State private var importCompleted = 0
    @State private var importTotal = 0

    /// Problems from the last import (skipped files / picker failure), shown in one alert.
    @State private var importProblems: [SkippedImport] = []
    @State private var showImportProblems = false

    /// Asset IDs currently placed on any page — used to badge "in use" thumbnails.
    private var usedAssetIDs: Set<UUID> {
        var ids = Set<UUID>()
        for spread in document.project.spreads {
            for page in [spread.leftPage, spread.rightPage] {
                for frame in page.frames {
                    if let id = frame.assetID { ids.insert(id) }
                }
            }
        }
        return ids
    }

    /// The project's assets in the tray's current sort order.
    private var displayedAssets: [Asset] {
        sortOrder.sorted(document.project.assets)
    }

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
                Menu {
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(TraySortOrder.allCases) { order in
                            Text(order.title).tag(order)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Sort", systemImage: "arrow.up.arrow.down")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort photos")
                .disabled(document.project.assets.isEmpty)
                Button {
                    isImporting = true
                } label: {
                    Label("Import Photos…", systemImage: "plus")
                        .labelStyle(.iconOnly)
                }
                .help("Import Photos…")
                .disabled(isImportingPhotos)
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
        .sheet(isPresented: $isImportingPhotos) {
            ImportProgressView(completed: importCompleted, total: importTotal)
                .interactiveDismissDisabled(true)
        }
        .alert("Some photos weren't imported", isPresented: $showImportProblems) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importProblemSummary)
        }
    }

    private var importProblemSummary: String {
        let shown = importProblems.prefix(8).map { "\($0.fileName): \($0.reason)" }
        let extra = importProblems.count - shown.count
        return shown.joined(separator: "\n") + (extra > 0 ? "\n…and \(extra) more" : "")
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
            .disabled(isImportingPhotos)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private var assetGrid: some View {
        VStack(spacing: 0) {
            if isRemoveTargeted {
                Text("Drop here to remove from the book")
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(Color.red.opacity(0.12))
            } else if selection.count > 1 {
                Text("\(selection.count) selected — drag onto a page")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12))
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(displayedAssets) { asset in
                        AssetThumbnailView(
                            asset: asset,
                            document: $document,
                            isSelected: selection.contains(asset.id),
                            isUsed: usedAssetIDs.contains(asset.id),
                            dragPayload: dragPayload(for: asset)
                        )
                        .onTapGesture { toggleSelection(asset.id) }
                    }
                }
                .padding(8)
            }
        }
        // Dropping a *placed* photo back onto the tray removes it from its page.
        .dropDestination(for: String.self) { items, _ in
            handleRemoveDrop(items)
        } isTargeted: { targeted in
            isRemoveTargeted = targeted
        }
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.red, lineWidth: isRemoveTargeted ? 2 : 0)
                .padding(2)
                .allowsHitTesting(false)
        )
    }

    /// The drag payload for an asset: if it's part of a multi-selection, carry the
    /// whole selection so dropping places them all at once.
    private func dragPayload(for asset: Asset) -> String {
        if selection.contains(asset.id) && selection.count > 1 {
            // `selection` is unordered; carry the photos in tray order so they
            // land on the page in the order the user sees them.
            let ordered = displayedAssets.map(\.id).filter { selection.contains($0) }
            return PhotoDragItem.tray(ordered).encoded
        }
        return PhotoDragItem.tray([asset.id]).encoded
    }

    /// Removes a placed photo from its page when it's dragged back onto the tray.
    /// Only acts on `.frame` payloads (a tray→tray drag is ignored).
    private func handleRemoveDrop(_ items: [String]) -> Bool {
        guard let item = PhotoDragItem.decode(items),
              case let .frame(spreadIndex, side, frameIndex) = item.source,
              spreadIndex < document.project.spreads.count else { return false }

        editor.perform("Remove Photo") {
            switch side {
            case .left:
                guard frameIndex < document.project.spreads[spreadIndex].leftPage.frames.count else { return }
                document.project.spreads[spreadIndex].leftPage.frames[frameIndex].assetID = nil
                document.project.spreads[spreadIndex].leftPage.frames[frameIndex].transform = .identity
            case .right:
                guard frameIndex < document.project.spreads[spreadIndex].rightPage.frames.count else { return }
                document.project.spreads[spreadIndex].rightPage.frames[frameIndex].assetID = nil
                document.project.spreads[spreadIndex].rightPage.frames[frameIndex].transform = .identity
            }
        }
        return true
    }

    private func toggleSelection(_ id: UUID) {
        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
    }

    // MARK: - Import Handling

    private func handleImport(result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importProblems = [SkippedImport(fileName: "Photo picker",
                                            reason: error.localizedDescription)]
            showImportProblems = true
        case .success(let urls):
            guard !urls.isEmpty else { return }

            importCompleted = 0
            importTotal = urls.count
            isImportingPhotos = true
            let existingHashes = Set(document.project.assets.compactMap(\.contentHash))

            // Import + on-device analysis are CPU/IO heavy; run them off the main
            // thread (mirrors the async export path) so the window stays responsive.
            DispatchQueue.global(qos: .userInitiated).async {
                let importResult = AssetImporter.importAssets(
                    from: urls,
                    analyze: true,
                    existingHashes: existingHashes
                ) { completed, total in
                    DispatchQueue.main.async {
                        importCompleted = completed
                        importTotal = total
                    }
                }
                DispatchQueue.main.async {
                    document.project.assets.append(contentsOf: importResult.assets)
                    document.pendingAssetData.merge(importResult.assetData) { _, new in new }
                    document.pendingThumbnailData.merge(importResult.thumbnailData) { _, new in new }
                    isImportingPhotos = false
                    if !importResult.skipped.isEmpty {
                        importProblems = importResult.skipped
                        showImportProblems = true
                    }
                }
            }
        }
    }
}

// MARK: - TraySortOrder

/// Display order for the photo tray.
enum TraySortOrder: String, CaseIterable, Identifiable {
    case importOrder, name, date, quality

    var id: String { rawValue }

    var title: String {
        switch self {
        case .importOrder: return "Import Order"
        case .name:        return "Name"
        case .date:        return "Capture Date"
        case .quality:     return "Quality"
        }
    }

    /// Returns `assets` in this order. Name ties and undated photos fall back to
    /// import order; undated photos sort after dated ones; unscored photos sort last.
    func sorted(_ assets: [Asset]) -> [Asset] {
        let indexed = Array(assets.enumerated())
        let result: [(offset: Int, element: Asset)]
        switch self {
        case .importOrder:
            return assets
        case .name:
            result = indexed.sorted {
                let c = $0.element.originalFileName.localizedStandardCompare($1.element.originalFileName)
                return c == .orderedSame ? $0.offset < $1.offset : c == .orderedAscending
            }
        case .date:
            result = indexed.sorted {
                switch ($0.element.captureDate, $1.element.captureDate) {
                case let (a?, b?) where a != b: return a < b
                case (.some, nil):              return true
                case (nil, .some):              return false
                default:                        return $0.offset < $1.offset
                }
            }
        case .quality:
            result = indexed.sorted {
                let a = $0.element.qualityScore ?? -1, b = $1.element.qualityScore ?? -1
                return a == b ? $0.offset < $1.offset : a > b
            }
        }
        return result.map(\.element)
    }
}

// MARK: - AssetThumbnailView

struct AssetThumbnailView: View {
    let asset: Asset
    @Binding var document: SmartFotoDocument
    var isSelected: Bool = false
    /// Whether this photo is placed somewhere in the book (shows an "in use" badge).
    var isUsed: Bool = false
    var dragPayload: String = ""

    /// Served from the shared cache, so scrolling and re-renders don't decode
    /// the thumbnail again each time.
    var thumbnail: NSImage? {
        AssetImageProvider.shared.image(for: asset, in: document)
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
            // Dim photos already placed in the book…
            .opacity(isUsed ? 0.55 : 1.0)
            // …and badge them with a check so "used" reads at a glance.
            .overlay(alignment: .topTrailing) {
                if isUsed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white, Color.accentColor)
                        .padding(3)
                }
            }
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
