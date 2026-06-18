import SwiftUI

// MARK: - TemplateInspector

/// An inspector panel that shows all built-in `LayoutTemplate`s as a grid of
/// mini-diagrams. Selecting a template applies it to the currently focused page
/// and re-flows existing photo assignments into the new frame slots.
///
/// ### Re-flow policy
/// Existing `PhotoFrame` asset assignments — and their crop transforms — are
/// preserved by slot index via `LayoutTemplate.reflowedFrames(from:)`: the first
/// `min(old, N)` assignments carry forward, extras are dropped, and extra new
/// slots get empty frames. (The same quick presets are also available directly on
/// each page via the canvas layout bar.)
struct TemplateInspector: View {

    // MARK: - Inputs

    @Binding var document: SmartFotoDocument
    /// Index of the spread being edited.
    let spreadIndex: Int
    /// Which page within the spread: `true` = left, `false` = right.
    @State var editingLeftPage: Bool = true

    // MARK: - Body

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Page selector (left / right)
            pagePicker
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)

            Divider()

            Text("Layout")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            // Template grid
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 70, maximum: 100), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(LayoutTemplate.builtIn) { template in
                        TemplateThumbnailView(
                            template: template,
                            isSelected: currentTemplateID == template.id
                        )
                        .onTapGesture {
                            applyTemplate(template)
                        }
                    }
                }
                .padding(12)
            }

            Divider()

            // Info footer
            Group {
                if let tmpl = LayoutTemplate.template(for: currentTemplateID) {
                    Text("\(tmpl.name) · \(tmpl.frameRects.count) frame\(tmpl.frameRects.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .navigationTitle("Template")
    }

    // MARK: - Page Picker

    private var pagePicker: some View {
        Picker("Page", selection: $editingLeftPage) {
            Text("Left").tag(true)
            Text("Right").tag(false)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    // MARK: - Computed

    private var currentTemplateID: String {
        guard spreadIndex < document.project.spreads.count else { return "" }
        let spread = document.project.spreads[spreadIndex]
        return editingLeftPage ? spread.leftPage.templateID : spread.rightPage.templateID
    }

    // MARK: - Apply Template

    private func applyTemplate(_ template: LayoutTemplate) {
        guard spreadIndex < document.project.spreads.count else { return }
        if editingLeftPage {
            let old = document.project.spreads[spreadIndex].leftPage.frames
            document.project.spreads[spreadIndex].leftPage.templateID = template.id
            document.project.spreads[spreadIndex].leftPage.frames = template.reflowedFrames(from: old)
        } else {
            let old = document.project.spreads[spreadIndex].rightPage.frames
            document.project.spreads[spreadIndex].rightPage.templateID = template.id
            document.project.spreads[spreadIndex].rightPage.frames = template.reflowedFrames(from: old)
        }
    }
}

// MARK: - TemplateThumbnailView

/// Mini diagram showing the frame layout of a `LayoutTemplate` as filled rectangles.
private struct TemplateThumbnailView: View {

    let template: LayoutTemplate
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 4) {
            // Draw the layout with Canvas: it rasterises the rects directly, so it
            // can't hit SwiftUI's "invalid frame dimension" trap during LazyVGrid
            // scroll recycling, and it's far cheaper than dozens of nested views.
            Canvas { ctx, size in
                ctx.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .color(Color.secondary.opacity(0.08)))
                let fill = isSelected
                    ? Color.accentColor.opacity(0.55)
                    : Color.secondary.opacity(0.32)
                for codable in template.frameRects {
                    let r = codable.cgRect
                    let rect = CGRect(
                        x: r.minX * size.width,
                        y: r.minY * size.height,
                        width:  max(0, r.width)  * size.width,
                        height: max(0, r.height) * size.height
                    )
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(fill))
                }
            }
            .frame(width: 60, height: 76)
            .cornerRadius(3)
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.25),
                            lineWidth: isSelected ? 2 : 1)
            )

            Text(template.name)
                .font(.caption2)
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1)
        }
    }
}

