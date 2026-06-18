import SwiftUI

/// A read-only thumbnail render of a single page: its background plus each photo
/// cropped to its layout cell. The crop matches the editor (aspect-fill + zoom +
/// offset), so the navigator preview reflects what the page actually looks like.
/// Uses cached thumbnails via `AssetImageProvider`, so it's cheap to show many.
struct PagePreviewView: View {

    let page: Page
    let assets: [Asset]
    let document: SmartFotoDocument

    var body: some View {
        GeometryReader { geo in
            let bounds = CGRect(origin: .zero, size: geo.size)
            let template = LayoutTemplate.template(for: page.templateID)

            ZStack(alignment: .topLeading) {
                backgroundFill

                ForEach(page.frames) { frame in
                    let normRect = normalizedRect(for: frame, template: template)
                    let r = CanvasGeometry.frame(for: normRect, in: bounds)
                    cell(for: frame)
                        .frame(width: r.width, height: r.height)
                        .position(x: r.midX, y: r.midY)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var backgroundFill: some View {
        switch page.background {
        case .none:            Color.white
        case .color(let hex):  Color(hex: hex)
        }
    }

    private func normalizedRect(for frame: PhotoFrame, template: LayoutTemplate?) -> CGRect {
        if let t = template, frame.slotIndex < t.frameRects.count {
            return t.frameRects[frame.slotIndex].cgRect
        }
        return CGRect(x: 0, y: 0, width: 1, height: 1)
    }

    @ViewBuilder
    private func cell(for frame: PhotoFrame) -> some View {
        if let id = frame.assetID,
           let asset = assets.first(where: { $0.id == id }),
           let img = AssetImageProvider.shared.image(for: asset, in: document) {
            let t = frame.transform
            GeometryReader { g in
                Color.clear
                    .overlay(
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(CGFloat(t.scale))
                            .offset(x: CGFloat(t.offsetX) * g.size.width  / 2,
                                    y: CGFloat(t.offsetY) * g.size.height / 2)
                    )
                    .clipped()
            }
        } else {
            Color.secondary.opacity(0.12)
        }
    }
}
