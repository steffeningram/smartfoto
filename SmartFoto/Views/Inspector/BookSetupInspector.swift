import SwiftUI

/// The detail column inspector that lets the user change the book's
/// Blurb size, cover type, and paper type; and shows the current
/// page count with a validity indicator.
///
/// // TODO: M5 — Export section will appear here with PDF/X export options
/// // TODO: M4 — Add frame/text element inspector section when canvas selection is active
struct BookSetupInspector: View {

    @Binding var document: SmartFotoDocument

    @EnvironmentObject private var editor: DocumentEditor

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

    // MARK: - Undoable bindings

    private var sizeBinding: Binding<String> {
        Binding(
            get: { document.project.spec.blurbSizeID },
            set: { newID in
                editor.perform("Change Book Setup") {
                    document.project.spec.blurbSizeID = newID
                    document.project.spec.coerceToSupportedOptions()
                }
            }
        )
    }

    private var coverBinding: Binding<CoverType> {
        Binding(
            get: { document.project.spec.coverType },
            set: { newValue in editor.perform("Change Book Setup") { document.project.spec.coverType = newValue } }
        )
    }

    private var paperBinding: Binding<PaperType> {
        Binding(
            get: { document.project.spec.paperType },
            set: { newValue in editor.perform("Change Book Setup") { document.project.spec.paperType = newValue } }
        )
    }

    private var spacingBinding: Binding<PageSpacing> {
        Binding(
            get: { document.project.spacing },
            set: { newValue in editor.perform("Change Page Spacing") { document.project.pageSpacing = newValue } }
        )
    }

    // MARK: - Body

    var body: some View {
        Form {
            // ----- Book Setup -----
            Section("Book Setup") {
                Picker("Size", selection: sizeBinding) {
                    ForEach(availableSizes) { size in
                        Text(size.displayName).tag(size.id)
                    }
                }

                Picker("Cover", selection: coverBinding) {
                    ForEach(supportedCoverTypes) { cover in
                        Text(cover.displayName).tag(cover)
                    }
                }

                Picker("Paper", selection: paperBinding) {
                    ForEach(supportedPaperTypes) { paper in
                        Text(paper.displayName).tag(paper)
                    }
                }
            }

            // ----- Layout -----
            Section {
                Picker("Spacing", selection: spacingBinding) {
                    ForEach(PageSpacing.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Layout")
            } footer: {
                Text("White space around and between photos on every page. Full-bleed photos are unaffected.")
                    .font(.caption).foregroundStyle(.secondary)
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
}
