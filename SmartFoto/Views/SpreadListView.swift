import SwiftUI

/// Lists all spreads in the book and lets the user add, remove, or
/// duplicate them. Also shows a live page-count badge with a validity indicator.
///
/// // TODO: M4 — tapping a spread selects it for SpreadCanvasView display
struct SpreadListView: View {

    @Binding var document: SmartFotoDocument

    @State private var selectedSpreadID: UUID?

    // MARK: - Computed

    private var spreads: [Spread] { document.project.spreads }
    private var spec: BookSpec    { document.project.spec }

    private var interiorSpreads: [Spread] { spreads.filter { !$0.isCover } }
    private var interiorPageCount: Int    { interiorSpreads.count * 2 }
    private var pageCountIsValid: Bool    { spec.isValidPageCount(interiorPageCount) }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            pageCountBadge
            Divider()

            List(selection: $selectedSpreadID) {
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
                .disabled(selectedSpreadID == nil)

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
        // TODO: M4 - Tapping a spread will open it in SpreadCanvasView in the center pane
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

        return HStack(spacing: 10) {
            // Left page thumbnail
            pageThumbnail(page: spread.leftPage, label: leftPageNum)

            // Right page thumbnail
            pageThumbnail(page: spread.rightPage, label: rightPageNum)

            VStack(alignment: .leading, spacing: 2) {
                Text(spread.isCover ? "Cover" : "Pages \(leftPageNum)–\(rightPageNum)")
                    .font(.subheadline)
                    .fontWeight(spread.isCover ? .semibold : .regular)

                Text("Template: \(spread.leftPage.templateID)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func pageThumbnail(page: Page, label: String) -> some View {
        ZStack {
            Rectangle()
                .fill(Color.secondary.opacity(0.15))
                .frame(width: 36, height: 48)
                .cornerRadius(3)

            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        // TODO: M4 - Render actual page content thumbnail here
    }

    // MARK: - Actions

    private func addSpread() {
        let spread = Spread.makeBlank()
        document.project.spreads.append(spread)
        selectedSpreadID = spread.id
    }

    private func duplicateSelectedSpread() {
        guard
            let id = selectedSpreadID,
            let idx = spreads.firstIndex(where: { $0.id == id })
        else { return }

        let original = spreads[idx]
        let copy = Spread(
            id: UUID(),
            isCover: false,
            leftPage: original.leftPage,
            rightPage: original.rightPage
        )
        document.project.spreads.insert(copy, at: idx + 1)
        selectedSpreadID = copy.id
    }

    private func deleteSelectedSpread() {
        guard
            let id = selectedSpreadID,
            let idx = document.project.spreads.firstIndex(where: { $0.id == id }),
            !document.project.spreads[idx].isCover
        else { return }

        document.project.spreads.remove(at: idx)
        selectedSpreadID = nil
    }

    private var canDeleteSelected: Bool {
        guard
            let id = selectedSpreadID,
            let idx = spreads.firstIndex(where: { $0.id == id })
        else { return false }
        return !spreads[idx].isCover && spreads.count > 1
    }
}
