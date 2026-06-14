import SwiftUI

/// The detail column inspector that lets the user change the book's
/// Blurb size, cover type, and paper type; and shows the current
/// page count with a validity indicator.
///
/// // TODO: M5 — Export section will appear here with PDF/X export options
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

    private var totalPageCount: Int { document.project.spreads.count * 2 }
    private var pageCountIsValid: Bool { spec.isValidPageCount(totalPageCount) }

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
                        "\(totalPageCount) pages",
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

                if !pageCountIsValid {
                    Text(pageCountHint)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            // ----- Trim Size -----
            Section("Trim Size") {
                HStack {
                    Text("Width")
                    Spacer()
                    Text(String(format: "%.2f″", spec.trimSize.width))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack {
                    Text("Height")
                    Spacer()
                    Text(String(format: "%.2f″", spec.trimSize.height))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack {
                    Text("Bleed")
                    Spacer()
                    Text(String(format: "%.3f″", spec.bleed))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack {
                    Text("Safe margin")
                    Spacer()
                    Text(String(format: "%.3f″", spec.safeMargin))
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

    private var pageCountHint: String {
        let min = BookSpec.minPages
        let max = spec.maxPages()
        if totalPageCount < min {
            return "Add \(min - totalPageCount) more page(s) to meet the minimum."
        } else if totalPageCount > max {
            return "Remove \(totalPageCount - max) page(s) to stay within the maximum."
        } else if totalPageCount % 2 != 0 {
            return "Page count must be an even number."
        }
        return ""
    }
}
