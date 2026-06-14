import SwiftUI

// MARK: - TemplateInspector

/// An inspector panel that shows all built-in `LayoutTemplate`s as a grid of
/// mini-diagrams. Selecting a template applies it to the currently focused page
/// and re-flows existing photo assignments into the new frame slots.
///
/// ### Re-flow policy
/// Existing `PhotoFrame` asset assignments are preserved by slot index where
/// possible: if the new template has `N` frames, the first `min(old, N)` asset
/// IDs and their re-fitted transforms are carried forward; extra old assignments
/// are dropped; extra new slots get empty frames.
///
/// Transforms are re-computed via `CanvasGeometry.defaultAspectFillTransform`
/// using the new frame size in points — the current page point size is estimated
/// from the trim size in the spec (1 pt = 1/72 in → we use the book's trimSize
/// and a nominal 72 dpi so the reflow is spec-accurate even before the canvas
/// renders).
struct TemplateInspector: View {

    // MARK: - Inputs

    @Binding var document: SmartFotoDocument
    /// Index of the spread being edited.
    let spreadIndex: Int
    /// Which page within the spread: `true` = left, `false` = right.
    @State var editingLeftPage: Bool = true

    // MARK: - Constants

    /// Nominal points per inch used for transform reflow estimation.
    private let nominalPPI: CGFloat = 72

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

        let spec = document.project.spec
        let trimW = CGFloat(spec.trimSize.width)  * nominalPPI
        let trimH = CGFloat(spec.trimSize.height) * nominalPPI

        let pageDrawingBounds = CGRect(x: 0, y: 0, width: trimW, height: trimH)

        if editingLeftPage {
            let oldFrames = document.project.spreads[spreadIndex].leftPage.frames
            let newFrames = buildReflowedFrames(
                template: template,
                oldFrames: oldFrames,
                pageDrawingBounds: pageDrawingBounds
            )
            document.project.spreads[spreadIndex].leftPage.templateID = template.id
            document.project.spreads[spreadIndex].leftPage.frames = newFrames
        } else {
            let oldFrames = document.project.spreads[spreadIndex].rightPage.frames
            let newFrames = buildReflowedFrames(
                template: template,
                oldFrames: oldFrames,
                pageDrawingBounds: pageDrawingBounds
            )
            document.project.spreads[spreadIndex].rightPage.templateID = template.id
            document.project.spreads[spreadIndex].rightPage.frames = newFrames
        }
    }

    /// Builds re-flowed frames for the new template, preserving asset assignments
    /// by slot index. Transforms are recomputed with `CanvasGeometry` if the frame
    /// size changed.
    private func buildReflowedFrames(
        template: LayoutTemplate,
        oldFrames: [PhotoFrame],
        pageDrawingBounds: CGRect
    ) -> [PhotoFrame] {
        let assets = document.project.assets

        return template.frameRects.enumerated().map { (slotIdx, codableRect) in
            let frameRect = CanvasGeometry.frame(
                for: codableRect.cgRect,
                in: pageDrawingBounds
            )
            let frameSize = CGSize(width: frameRect.width, height: frameRect.height)

            // Carry forward the old assignment whose slotIndex matches.
            // If no slot matches (e.g. switching from 2-up to 4-up),
            // the new slot is left empty.
            let oldFrame = oldFrames.first(where: { $0.slotIndex == slotIdx })
            let assetID = oldFrame?.assetID

            // Recompute an aspect-fill transform for the new frame size
            let transform: PhotoTransform
            if let aid = assetID,
               let asset = assets.first(where: { $0.id == aid }) {
                let imgSize = CGSize(
                    width: CGFloat(asset.pixelWidth),
                    height: CGFloat(asset.pixelHeight)
                )
                transform = CanvasGeometry.defaultAspectFillTransform(
                    imagePixelSize: imgSize,
                    frameSize: frameSize
                )
            } else {
                transform = .identity
            }

            return PhotoFrame(
                slotIndex: slotIdx,
                assetID: assetID,
                transform: transform
            )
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

