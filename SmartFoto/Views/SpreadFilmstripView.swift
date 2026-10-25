import SwiftUI
import AppKit

// MARK: - SpreadFilmstripView

/// A horizontal filmstrip of live spread previews pinned to the bottom of the
/// editing window. Click a thumbnail (or press ←/→ while the canvas is focused)
/// to select a spread; the inline buttons add, duplicate, or delete spreads.
///
/// Replaces the old right-side `SpreadListView` navigator — moving it out of the
/// inspector both matches the desired layout and removes the nested scroll views
/// that were hanging/crashing the template gallery.
struct SpreadFilmstripView: View {

    @Binding var document: SmartFotoDocument

    /// Index (into `document.project.spreads`) of the selected spread, shared with
    /// the canvas and inspector.
    @Binding var selectedSpreadIndex: Int?

    @EnvironmentObject private var editor: DocumentEditor

    // MARK: - Computed

    private var spreads: [Spread] { document.project.spreads }
    private var spec: BookSpec    { document.project.spec }

    private var interiorPageCount: Int { spreads.filter { !$0.isCover }.count * 2 }
    private var pageCountIsValid: Bool { spec.isValidPageCount(interiorPageCount) }

    /// Fixed height of the horizontal preview strip: 64pt thumbnail + the cell's
    /// vertical padding + the page-range label + the strip's bottom padding.
    private let cellStripHeight: CGFloat = 104

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            Divider()

            HStack(spacing: 8) {
                pageCountBadge
                Spacer()
                managementButtons
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(Array(spreads.enumerated()), id: \.element.id) { index, spread in
                            spreadCell(spread: spread, index: index)
                                .id(spread.id)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
                // A horizontal ScrollView is greedy on the vertical axis: without a
                // height cap it expands to fill whatever it's offered. As a bottom
                // safe-area inset that let it balloon to nearly the full window,
                // squishing the canvas columns into a sliver and floating the strip
                // mid-window. Pin it to the cell height (64pt thumb + label + padding).
                .frame(height: cellStripHeight)
                .onChange(of: selectedSpreadIndex) { _, newValue in
                    guard let idx = newValue, idx < spreads.count else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(spreads[idx].id, anchor: .center)
                    }
                }
            }
        }
        .background(.bar)
    }

    // MARK: - Subviews

    private var pageCountBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: pageCountIsValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(pageCountIsValid ? .green : .orange)

            Text("\(interiorPageCount) interior pages")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)

            if let violation = spec.pageCountViolation(for: interiorPageCount) {
                Text("– \(violation)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var managementButtons: some View {
        HStack(spacing: 8) {
            Button {
                addSpread()
            } label: {
                Image(systemName: "plus.rectangle.on.rectangle")
            }
            .help("Add a blank spread")

            Button {
                duplicateSelectedSpread()
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .help("Duplicate selected spread")
            .disabled(selectedSpreadIndex == nil)

            Button(role: .destructive) {
                deleteSelectedSpread()
            } label: {
                Image(systemName: "trash")
            }
            .help("Delete selected spread")
            .disabled(!canDeleteSelected)
        }
        .buttonStyle(.borderless)
        .imageScale(.medium)
    }

    private func spreadCell(spread: Spread, index: Int) -> some View {
        let isSelected   = selectedSpreadIndex == index
        let leftPageNum  = index == 0 ? "BC" : "\(index * 2 - 1)"
        let rightPageNum = index == 0 ? "FC" : "\(index * 2)"
        let label        = spread.isCover ? "Cover" : "\(leftPageNum)–\(rightPageNum)"

        return VStack(spacing: 4) {
            HStack(spacing: 2) {
                pageThumbnail(page: spread.leftPage)
                pageThumbnail(page: spread.rightPage)
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(NSColor.windowBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                            lineWidth: isSelected ? 2 : 1)
            )

            Text(label)
                .font(.caption2)
                .foregroundStyle(isSelected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { selectedSpreadIndex = index }
    }

    /// A small live preview of a page, sized to the book's trim aspect ratio.
    private func pageThumbnail(page: Page) -> some View {
        let trim = spec.trimSize
        let h: CGFloat = 64
        let w = max(24, h * CGFloat(trim.width / max(trim.height, 0.01)))
        return PagePreviewView(page: page, assets: document.project.assets, document: document)
            .frame(width: w, height: h)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 2))
    }

    // MARK: - Actions

    private func addSpread() {
        editor.perform("Add Spread") {
            document.project.spreads.append(Spread.makeBlank())
        }
        selectedSpreadIndex = document.project.spreads.count - 1
    }

    private func duplicateSelectedSpread() {
        guard let idx = selectedSpreadIndex, idx < spreads.count else { return }
        editor.perform("Duplicate Spread") {
            let original = spreads[idx]
            let copy = Spread(
                id: UUID(),
                isCover: false,
                leftPage: original.leftPage.duplicated(),
                rightPage: original.rightPage.duplicated()
            )
            document.project.spreads.insert(copy, at: idx + 1)
        }
        selectedSpreadIndex = idx + 1
    }

    private func deleteSelectedSpread() {
        guard
            let idx = selectedSpreadIndex,
            idx < document.project.spreads.count,
            !document.project.spreads[idx].isCover
        else { return }

        editor.perform("Delete Spread") {
            document.project.spreads.remove(at: idx)
        }
        if idx > 0 {
            selectedSpreadIndex = idx - 1
        } else if !document.project.spreads.isEmpty {
            selectedSpreadIndex = 0
        } else {
            selectedSpreadIndex = nil
        }
    }

    private var canDeleteSelected: Bool {
        guard let idx = selectedSpreadIndex, idx < spreads.count else { return false }
        return !spreads[idx].isCover && spreads.count > 1
    }
}
