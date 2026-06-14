import SwiftUI

/// The detail column inspector that lets the user change the book's
/// Blurb size, cover type, and paper type; and shows the current
/// page count with a validity indicator.
///
/// // TODO: M5 — Export section will appear here with PDF/X export options
/// // TODO: M4 — Add frame/text element inspector section when canvas selection is active
struct BookSetupInspector: View {

    @Binding var document: SmartFotoDocument

    // MARK: - Computed helpers

    private var spec: BookSpec { document.project.spec }

    private var availableSizes: [BlurbSize] { BlurbCatalog.shared.sizes }

    private var supportedCoverTypes: [CoverType] {
        guard let size = BlurbCatalog.shared.size(for: spec.blurbSizeID) else {
            return CoverType.allCases
        }
        return CoverType.allCases.filter { size.supportedCoverTypes.contains($0.rawValue) }
    }

    private var supportedPaperTypes: [PaperType] {
        guard let size = BlurbCatalog.shared.size(for: spec.blurbSizeID) else {
            return PaperType.allCases
        }
        return PaperType.allCases.filter { size.supportedPaperTypes.contains($0.rawValue) }
    }

    private var interiorPageCount: Int {
        document.project.spreads.filter { !$0.isCover }.count * 2
    }
    private var pageCountIsValid: Bool { spec.isValidPageCount(interiorPageCount) }

    // MARK: - Body

    var body: some View {
        Form {
            // ----- Book Setup -----
            Section("Book Setup") {
                Picker("Size", selection: $document.project.spec.blurbSizeID) {
                    ForEach(availableSizes) { size in
                        Text(size.displayName).tag(size.id)
                    }
                }
                .onChange(of: document.project.spec.blurbSizeID) { _, _ in
                    coerceCoverAndPaperTypes()
                }

                Picker("Cover", selection: $document.project.spec.coverType) {
                    ForEach(supportedCoverTypes) { cover in
                        Text(cover.displayName).tag(cover)
                    }
                }

                Picker("Paper", selection: $document.project.spec.paperType) {
                    ForEach(supportedPaperTypes) { paper in
                        Text(paper.displayName).tag(paper)
                    }
                }
            }

            // ----- Page Count -----
            Section("Page Count") {
                HStack {
                    Label(
                        "\(interiorPageCount) interior pages",
                        systemImage: pageCountIsValid
                            ? "checkmark.circle.fill"
                            : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(pageCountIsValid ? .green : .orange)

                    Spacer()

                    Text("min \(BookSpec.minPages)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let violation = spec.pageCountViolation(for: interiorPageCount) {
                    Text(violation)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            // ----- Print Specs -----
            Section("Print Specs") {
                LabeledContent("Trim") {
                    Text(String(format: "%.0f\" × %.0f\"",
                                spec.trimSize.width,
                                spec.trimSize.height))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                LabeledContent("Bleed") {
                    Text(String(format: "%.3f\"", spec.bleed))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                LabeledContent("Safe margin") {
                    Text(String(format: "%.3f\"", spec.safeMargin))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Inspector")
    }

    // MARK: - Helpers

    /// If the current cover/paper type is not supported by the newly selected
    /// size, reset them to the first available option.
    private func coerceCoverAndPaperTypes() {
        if !supportedCoverTypes.contains(spec.coverType) {
            document.project.spec.coverType = supportedCoverTypes.first ?? .softcover
        }
        if !supportedPaperTypes.contains(spec.paperType) {
            document.project.spec.paperType = supportedPaperTypes.first ?? .standard
        }
    }
}
