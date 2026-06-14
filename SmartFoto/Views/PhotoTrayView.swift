import SwiftUI
import UniformTypeIdentifiers

/// The sidebar panel that displays imported photo assets and provides
/// an "Import Photos…" button to add more.
///
/// Assets are shown as a grid of thumbnails (placeholder rectangles for
/// now, since actual image data lives inside the document package on disk).
///
/// // TODO: M4 — assets will be droppable onto SpreadCanvasView frames
struct PhotoTrayView: View {

    @Binding var document: SmartFotoDocument

    @State private var isImporting = false
    @State private var importError: Error?
    @State private var showImportError = false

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
            handleImportResult(result)
        }
        .alert("Import Error", isPresented: $showImportError, presenting: importError) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error.localizedDescription)
        }
    }

    // MARK: - Subviews

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("No photos yet")
                .foregroundStyle(.secondary)
            Button("Import Photos…") {
                isImporting = true
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }

    private var assetGrid: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(document.project.assets) { asset in
                    assetThumbnail(for: asset)
                }
            }
            .padding(8)
        }
    }

    private func assetThumbnail(for asset: Asset) -> some View {
        VStack(spacing: 4) {
            // Placeholder rectangle — real thumbnail is inside the document package.
            // TODO: M4 — load thumbnail data from the document package FileWrapper.
            Rectangle()
                .fill(Color.secondary.opacity(0.25))
                .aspectRatio(1, contentMode: .fit)
                .overlay(
                    Image(systemName: "photo")
                        .foregroundStyle(.secondary)
                )
                .cornerRadius(4)
                .onDrag {
                    // Provide the asset UUID string so canvas frames can accept drops.
                    let provider = NSItemProvider()
                    provider.registerDataRepresentation(
                        forTypeIdentifier: UTType.plainText.identifier,
                        visibility: .all
                    ) { completion in
                        let data = asset.id.uuidString.data(using: .utf8)
                        completion(data, nil)
                        return nil
                    }
                    return provider
                }

            Text(asset.originalFileName)
                .font(.caption2)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Import Handling

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            importError = error
            showImportError = true

        case .success(let urls):
            Task {
                do {
                    try await AssetImporter.importAssets(from: urls, into: &document)
                } catch {
                    await MainActor.run {
                        importError = error
                        showImportError = true
                    }
                }
            }
        }
    }
}
