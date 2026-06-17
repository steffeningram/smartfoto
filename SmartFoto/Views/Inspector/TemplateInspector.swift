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
        editingLeftPage
            ? document.project.spreads[spreadIndex].leftPage.templateID
            : document.project.spreads[spreadIndex].rightPage.templateID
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
            ZStack {
                // Page background
                Rectangle()
                    .fill(Color.secondary.opacity(0.08))

                // Frame rects as filled blocks
                GeometryReader { geo in
                    let size = geo.size
                    ForEach(Array(template.frameRects.enumerated()), id: \.offset) { _, codable in
                        let r = codable.cgRect
                        Rectangle()
                            .fill(isSelected
                                  ? Color.accentColor.opacity(0.5)
                                  : Color.secondary.opacity(0.3))
                            .frame(
                                width:  r.width  * size.width,
                                height: r.height * size.height
                            )
                            .position(
                                x: (r.minX + r.width  / 2) * size.width,
                                y: (r.minY + r.height / 2) * size.height
                            )
                    }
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

