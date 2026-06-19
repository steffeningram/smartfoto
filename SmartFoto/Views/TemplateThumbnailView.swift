import SwiftUI

// MARK: - TemplateThumbnailView

/// Mini diagram showing the frame layout of a `LayoutTemplate` as filled rectangles.
///
/// Shared by the top `LayoutPickerBar` (and previously the right-side inspector). Uses
/// `Canvas` to rasterise the rects directly so it can't hit SwiftUI's "invalid frame
/// dimension" trap during `LazyVGrid`/`LazyHStack` scroll recycling, and it's far
/// cheaper than dozens of nested views.
struct TemplateThumbnailView: View {

    let template: LayoutTemplate
    let isSelected: Bool

    /// Thumbnail diagram size. Defaults match the old inspector grid; the top bar
    /// passes a slightly smaller size.
    var diagramWidth: CGFloat = 60
    var diagramHeight: CGFloat = 76

    var body: some View {
        VStack(spacing: 4) {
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
            .frame(width: diagramWidth, height: diagramHeight)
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
