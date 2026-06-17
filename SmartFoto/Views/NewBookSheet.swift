import SwiftUI

/// Modal sheet shown when a new document has no spreads configured.
/// Lets the user pick a Blurb size, cover type, and paper type, then
/// seeds the project with the minimum required spreads.
struct NewBookSheet: View {

    @Binding var document: SmartFotoDocument
    @Binding var isPresented: Bool

    // MARK: - Local state

    @State private var selectedSizeID: String
    @State private var selectedCoverType: CoverType
    @State private var selectedPaperType: PaperType

    // MARK: - Init

    init(document: Binding<SmartFotoDocument>, isPresented: Binding<Bool>) {
        self._document    = document
        self._isPresented = isPresented

        let existing = document.wrappedValue.project.spec
        _selectedSizeID    = State(initialValue: existing.blurbSizeID)
        _selectedCoverType = State(initialValue: existing.coverType)
        _selectedPaperType = State(initialValue: existing.paperType)
    }

    // MARK: - Computed helpers

    private var sizes: [BlurbSize] { BlurbCatalog.shared.sizes }

    private var supportedCoverTypes: [CoverType] {
        guard let size = BlurbCatalog.shared.size(for: selectedSizeID) else {
            return CoverType.allCases
        }
        return CoverType.allCases.filter { size.supportedCoverTypes.contains($0.rawValue) }
    }

    private var supportedPaperTypes: [PaperType] {
        guard let size = BlurbCatalog.shared.size(for: selectedSizeID) else {
            return PaperType.allCases
        }
        return PaperType.allCases.filter { size.supportedPaperTypes.contains($0.rawValue) }
    }

    private var selectedSize: BlurbSize? {
        BlurbCatalog.shared.size(for: selectedSizeID)
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            // Title bar
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("New Photo Book")
                        .font(.title2.bold())
                    Text("Choose a Blurb format to get started.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()

            Divider()

            // Form
            Form {
                Section("Book Format") {
                    Picker("Size", selection: $selectedSizeID) {
                        ForEach(sizes) { size in
                            Text(size.displayName).tag(size.id)
                        }
                    }
                    .onChange(of: selectedSizeID) { _, _ in
                        coerceCoverAndPaperTypes()
                    }

                    Picker("Cover", selection: $selectedCoverType) {
                        ForEach(supportedCoverTypes) { cover in
                            Text(cover.displayName).tag(cover)
                        }
                    }

                    Picker("Paper", selection: $selectedPaperType) {
                        ForEach(supportedPaperTypes) { paper in
                            Text(paper.displayName).tag(paper)
                        }
                    }
                }

                if let size = selectedSize {
                    Section("Dimensions") {
                        HStack {
                            Text("Trim size")
                            Spacer()
                            Text(String(format: "%.0f\" × %.0f\"",
                                        size.trimWidthInches,
                                        size.trimHeightInches))
                                .foregroundStyle(.secondary)
                        }
                        HStack {
                            Text("Minimum pages")
                            Spacer()
                            Text("\(BookSpec.minPages)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()

            // Buttons
            HStack {
                Button("Cancel") {
                    // Keep the existing (already-seeded) project; just don't show
                    // the setup sheet again this session.
                    document.isNewlyCreated = false
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Create Book") {
                    createBook()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
            .padding()
        }
        .frame(minWidth: 420, minHeight: 380)
    }

    // MARK: - Actions

    private func createBook() {
        let spec = BookSpec(
            blurbSizeID: selectedSizeID,
            coverType: selectedCoverType,
            paperType: selectedPaperType
        )
        document.project = BookProject.new(spec: spec)
        // The new project references no assets, so drop any image blobs imported
        // before "Create Book" — otherwise they persist as orphaned data in the
        // package, never referenced again.
        document.pendingAssetData.removeAll()
        document.pendingThumbnailData.removeAll()
        document.isNewlyCreated = false
        isPresented = false
    }

    /// Snap cover/paper type back to a supported value when size changes.
    private func coerceCoverAndPaperTypes() {
        if !supportedCoverTypes.contains(selectedCoverType) {
            selectedCoverType = supportedCoverTypes.first ?? .softcover
        }
        if !supportedPaperTypes.contains(selectedPaperType) {
            selectedPaperType = supportedPaperTypes.first ?? .standard
        }
    }
}
