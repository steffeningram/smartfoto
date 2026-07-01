import SwiftUI

// MARK: - LayoutPickerBar

/// Horizontal bar shown directly above the spread canvas. Replaces the old
/// right-side `TemplateInspector`: layout choices belong on top of the book
/// preview, the right panel is reserved for settings/info.
///
/// Contents (left → right):
/// - **Left / Right** page selector (which page templates apply to).
/// - **Photos** count selector — changes how many photos the active page holds
///   (applies the default template for that count, preserving photos/crops).
/// - A horizontal scroll of **only the templates whose slot count matches the
///   active page's current photo count** (e.g. 3 photos → 3-slot layouts).
struct LayoutPickerBar: View {

    @Binding var document: SmartFotoDocument
    /// Index of the spread being edited.
    let spreadIndex: Int
    /// Which page within the spread layout changes target.
    @Binding var activeSide: PageSide

    @EnvironmentObject private var editor: DocumentEditor

    // MARK: - Fixed height

    /// A horizontal ScrollView is greedy on the vertical axis; pin the strip so it
    /// can't balloon (see the filmstrip gotcha).
    private let barHeight: CGFloat = 92

    // MARK: - Derived

    private var activePage: Page? {
        guard spreadIndex < document.project.spreads.count else { return nil }
        let spread = document.project.spreads[spreadIndex]
        return activeSide == .left ? spread.leftPage : spread.rightPage
    }

    private var currentTemplateID: String { activePage?.templateID ?? "" }

    /// Photo count drives which layouts are offered. An empty page is treated as
    /// one slot so the user always sees at least the single-photo layouts.
    private var slotCount: Int { max(1, activePage?.photoCount ?? 0) }

    /// Templates whose slot count matches the active page's photo count.
    private var matchingTemplates: [LayoutTemplate] {
        LayoutTemplate.builtIn.filter { $0.slotCount == slotCount }
    }

    /// Distinct photo counts that have at least one built-in template, for the
    /// "Photos" selector.
    private var availableCounts: [Int] {
        Array(Set(LayoutTemplate.builtIn.map(\.slotCount))).sorted()
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                pagePicker
                Divider().frame(height: 24)
                photoCountMenu
                Divider().frame(height: 24)
                templateStrip
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(height: barHeight)

            Divider()
        }
        .background(.bar)
    }

    // MARK: - Subviews

    private var pagePicker: some View {
        Picker("Page", selection: $activeSide) {
            Text("Left").tag(PageSide.left)
            Text("Right").tag(PageSide.right)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }

    private var photoCountMenu: some View {
        Menu {
            ForEach(availableCounts, id: \.self) { count in
                Button {
                    setPhotoCount(count)
                } label: {
                    if count == slotCount {
                        Label("\(count) photo\(count == 1 ? "" : "s")", systemImage: "checkmark")
                    } else {
                        Text("\(count) photo\(count == 1 ? "" : "s")")
                    }
                }
            }
        } label: {
            Label("\(slotCount) photo\(slotCount == 1 ? "" : "s")", systemImage: "square.grid.2x2")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Number of photos on this page")
    }

    private var templateStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(matchingTemplates) { template in
                    TemplateThumbnailView(
                        template: template,
                        isSelected: currentTemplateID == template.id,
                        diagramWidth: 44,
                        diagramHeight: 54
                    )
                    .contentShape(Rectangle())
                    .onTapGesture { apply(template) }
                }
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Actions

    private func apply(_ template: LayoutTemplate) {
        guard spreadIndex < document.project.spreads.count else { return }
        editor.perform("Change Layout") {
            switch activeSide {
            case .left:  document.project.spreads[spreadIndex].leftPage.applyTemplate(template)
            case .right: document.project.spreads[spreadIndex].rightPage.applyTemplate(template)
            }
        }
    }

    /// Changes the photo count by applying the default template for that count,
    /// reflowing existing photos/crops into the new slots.
    private func setPhotoCount(_ count: Int) {
        let template = LayoutTemplate.template(forPhotoCount: count)
        apply(template)
    }
}
