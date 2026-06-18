import SwiftUI

// MARK: - SpreadListView

/// Lists all spreads in the book and lets the user add, remove, or duplicate
/// them. Also shows a live page-count badge with a validity indicator.
///
/// `selectedSpreadIndex` is passed in from `ProjectWindow` so the canvas and
/// the inspector are both driven by the same selection.
struct SpreadListView: View {

    @Binding var document: SmartFotoDocument

    /// The index of the selected spread within `document.project.spreads`.
    /// `nil` means nothing is selected.
    @Binding var selectedSpreadIndex: Int?

    // MARK: - Computed

    private var spreads: [Spread] { document.project.spreads }
    private var spec: BookSpec    { document.project.spec }

    private var interiorSpreads: [Spread] { spreads.filter { !$0.isCover } }
    private var interiorPageCount: Int    { interiorSpreads.count * 2 }
    private var pageCountIsValid: Bool    { spec.isValidPageCount(interiorPageCount) }

    /// The UUID of the currently selected spread (or nil).
    private var selectedSpreadID: UUID? {
        guard let idx = selectedSpreadIndex, idx < spreads.count else { return nil }
        return spreads[idx].id
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            pageCountBadge
            Divider()

            List(selection: Binding(
                get: { selectedSpreadID },
                set: { newID in
                    if let id = newID,
                       let idx = spreads.firstIndex(where: { $0.id == id }) {
                        selectedSpreadIndex = idx
                    } else {
                        selectedSpreadIndex = nil
                    }
                }
            )) {
                ForEach(Array(spreads.enumerated()), id: \.element.id) { index, spread in
                    spreadRow(spread: spread, index: index)
                        .tag(spread.id)
                }
            }
            .listStyle(.sidebar)
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    addSpread()
                } label: {
                    Label("Add Spread", systemImage: "plus.rectangle.on.rectangle")
                }
                .help("Add a blank spread")

                Button {
                    duplicateSelectedSpread()
                } label: {
                    Label("Duplicate Spread", systemImage: "doc.on.doc")
                }
                .help("Duplicate selected spread")
                .disabled(selectedSpreadIndex == nil)

                Button(role: .destructive) {
                    deleteSelectedSpread()
                } label: {
                    Label("Delete Spread", systemImage: "trash")
                }
                .help("Delete selected spread")
                .disabled(!canDeleteSelected)
            }
        }
        .navigationTitle("Spreads")
    }

    // MARK: - Subviews

    private var pageCountBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: pageCountIsValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(pageCountIsValid ? .green : .orange)

            Text("\(interiorPageCount) interior pages")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.primary)

            if let violation = spec.pageCountViolation(for: interiorPageCount) {
                Text("– \(violation)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func spreadRow(spread: Spread, index: Int) -> some View {
        let leftPageNum  = index == 0 ? "BC" : "\(index * 2 - 1)"
        let rightPageNum = index == 0 ? "FC" : "\(index * 2)"

        return HStack(spacing: 8) {
            // Live two-page preview (back|front for the cover).
            pageThumbnail(page: spread.leftPage)
            pageThumbnail(page: spread.rightPage)

            VStack(alignment: .leading, spacing: 2) {
                Text(spread.isCover ? "Cover" : "Pages \(leftPageNum)–\(rightPageNum)")
                    .font(.subheadline)
                    .fontWeight(spread.isCover ? .semibold : .regular)

                Text(spread.isCover ? "Back · Front" : "Pages \(leftPageNum)–\(rightPageNum)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }

    /// A small live preview of a page, sized to the book's trim aspect ratio.
    private func pageThumbnail(page: Page) -> some View {
        let trim = spec.trimSize
        let h: CGFloat = 52
        let w = max(20, h * CGFloat(trim.width / max(trim.height, 0.01)))
        return PagePreviewView(page: page, assets: document.project.assets, document: document)
            .frame(width: w, height: h)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.3)))
    }

    // MARK: - Actions

    private func addSpread() {
        let spread = Spread.makeBlank()
        document.project.spreads.append(spread)
        selectedSpreadIndex = document.project.spreads.count - 1
    }

    private func duplicateSelectedSpread() {
        guard
            let idx = selectedSpreadIndex,
            idx < spreads.count
        else { return }

        let original = spreads[idx]
        let copy = Spread(
            id: UUID(),
            isCover: false,
            leftPage: original.leftPage,
            rightPage: original.rightPage
        )
        document.project.spreads.insert(copy, at: idx + 1)
        selectedSpreadIndex = idx + 1
    }

    private func deleteSelectedSpread() {
        guard
            let idx = selectedSpreadIndex,
            idx < document.project.spreads.count,
            !document.project.spreads[idx].isCover
        else { return }

        document.project.spreads.remove(at: idx)
        // Select the spread before it, or the new spread at the same index
        if idx > 0 {
            selectedSpreadIndex = idx - 1
        } else if !document.project.spreads.isEmpty {
            selectedSpreadIndex = 0
        } else {
            selectedSpreadIndex = nil
        }
    }

    private var canDeleteSelected: Bool {
        guard
            let idx = selectedSpreadIndex,
            idx < spreads.count
        else { return false }
        return !spreads[idx].isCover && spreads.count > 1
    }
}
