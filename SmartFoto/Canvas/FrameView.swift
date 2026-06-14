import SwiftUI
import AppKit

// MARK: - FrameView

/// A single photo frame slot rendered on the spread canvas.
///
/// ### Interaction model
/// This view is implemented entirely in SwiftUI using `DragGesture` and
/// `MagnificationGesture`. AppKit's `NSViewRepresentable` was considered but
/// rejected: SwiftUI gestures compose correctly with the parent scroll/pan
/// gestures on macOS 14 and the clip+transform approach is cleaner with
/// `GeometryReader` than an `NSView` sublayer chain.
///
/// ### Photo rendering
/// The photo is displayed by applying `PhotoTransform` as a SwiftUI
/// `.scaleEffect` + `.offset` inside a `.clipped()` frame. This is purely
/// visual — the authoritative crop is computed via `CanvasGeometry.sourceRect`
/// for the PDF exporter.
///
/// The view accepts drops of `String` payloads (asset UUID strings) vended by
/// `AssetThumbnailView.draggable(asset.id.uuidString)` via SwiftUI's built-in
/// `Transferable` conformance on `String`.
struct FrameView: View {

    // MARK: - Inputs

    /// The index of this frame within the page's `frames` array (not `slotIndex`).
    let frameIndex: Int
    /// Binding to the frame model on the page (within the document).
    @Binding var frame: PhotoFrame
    /// All assets in the project, needed to look up the asset by ID.
    let assets: [Asset]
    /// The document, passed to `AssetImageProvider` for image resolution.
    let document: SmartFotoDocument
    /// Whether this frame is currently selected.
    let isSelected: Bool
    /// Called when the user taps the frame to select it.
    let onSelect: () -> Void

    // MARK: - Gesture state

    /// Snapshot of the transform at the start of a pan gesture.
    @State private var panStartTransform: PhotoTransform? = nil
    /// Snapshot of the transform at the start of a zoom gesture.
    @State private var zoomStartTransform: PhotoTransform? = nil
    @State private var isDragOver: Bool = false

    // MARK: - Computed

    private var assignedAsset: Asset? {
        guard let assetID = frame.assetID else { return nil }
        return assets.first { $0.id == assetID }
    }

    private var image: NSImage? {
        guard let asset = assignedAsset else { return nil }
        return AssetImageProvider.shared.image(for: asset, in: document)
    }

    // MARK: - Body

    var body: some View {
        GeometryReader { geo in
            let frameSize = geo.size
            ZStack {
                // Background / placeholder
                if frame.assetID == nil {
                    emptyPlaceholder(isDragOver: isDragOver)
                } else {
                    photoContent(frameSize: frameSize)
                }

                // Selection chrome
                if isSelected {
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }

                // Drop-over highlight
                if isDragOver {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentColor.opacity(0.25))
                        .allowsHitTesting(false)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }
            // Pan gesture (only active on selected, assigned frames)
            .gesture(panGesture(frameSize: frameSize))
            // Zoom gesture (only active on selected, assigned frames)
            .gesture(zoomGesture(frameSize: frameSize))
            // Drop target: accepts String (asset UUID string)
            .dropDestination(for: String.self) { items, _ in
                handleDrop(items: items, frameSize: frameSize)
            } isTargeted: { targeted in
                isDragOver = targeted
            }
        }
    }

    // MARK: - Subviews

    /// The photo rendered with the current PhotoTransform via scale+offset.
    @ViewBuilder
    private func photoContent(frameSize: CGSize) -> some View {
        if let nsImage = image {
            let imgSize = CGSize(
                width: CGFloat(assignedAsset?.pixelWidth ?? 1),
                height: CGFloat(assignedAsset?.pixelHeight ?? 1)
            )
            let t = frame.transform
            // Map transform → SwiftUI scale/offset:
            // scale: t.scale maps image pixels to frame points
            // displayScale is how large the image renders at t.scale=1
            // At t.scale the image covers frameSize; we render it at that scale
            // then offset by (offsetX * frameSize.width/2, offsetY * frameSize.height/2)
            // Note: SwiftUI .scaleEffect scales around the view centre, and
            // the image's "natural" size in SwiftUI is the NSImage size in points
            // (which is pixels/screen-scale). We use .resizable + .scaledToFill
            // so the image fills the frame at scale=1, then apply additional scale.
            //
            // Simpler model: render the image at the frame bounds via .resizable +
            // .scaledToFill (which is equivalent to aspect-fill at scale = minFill),
            // then apply (t.scale / minFillScale) extra zoom and the offset.
            // We compute minFillScale = max(fw/iw, fh/ih) to match CanvasGeometry.
            let minFillScale: Double = {
                guard imgSize.width > 0, imgSize.height > 0 else { return 1 }
                return max(
                    Double(frameSize.width)  / Double(imgSize.width),
                    Double(frameSize.height) / Double(imgSize.height)
                )
            }()
            // t.scale is the "absolute" aspect-fill factor from CanvasGeometry.
            // We divide by minFillScale to get the additional zoom relative to
            // the .scaledToFill baseline that SwiftUI already applies.
            let extraScale = CGFloat(t.scale / max(minFillScale, 1e-6))
            // Offset in points from center
            let offsetX = CGFloat(t.offsetX) * frameSize.width  / 2.0
            let offsetY = CGFloat(t.offsetY) * frameSize.height / 2.0

            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .scaleEffect(extraScale)
                .offset(x: offsetX, y: offsetY)
                .allowsHitTesting(false)
        } else {
            // Asset assigned but no image data (post-save scenario)
            ZStack {
                Color.secondary.opacity(0.15)
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
            }
            .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func emptyPlaceholder(isDragOver: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2)
                .fill(isDragOver
                      ? Color.accentColor.opacity(0.15)
                      : Color.secondary.opacity(0.08))
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(
                    isDragOver ? Color.accentColor : Color.secondary.opacity(0.4),
                    style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])
                )
            VStack(spacing: 6) {
                Image(systemName: isDragOver ? "arrow.down.circle.fill" : "photo.badge.plus")
                    .font(.system(size: 22))
                    .foregroundStyle(isDragOver ? Color.accentColor : .secondary)
                Text("Drop Photo")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Gestures

    /// Pan (drag) gesture to reposition the photo within the crop window.
    /// Only active when the frame is selected and has a photo assigned.
    private func panGesture(frameSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard frame.assetID != nil, isSelected else { return }
                if panStartTransform == nil {
                    panStartTransform = frame.transform
                }
                guard let start = panStartTransform else { return }
                let (dx, dy) = CanvasGeometry.dragDeltaToNormalisedOffset(
                    dragTranslation: value.translation,
                    transform: start,
                    frameSize: frameSize
                )
                let candidate = PhotoTransform(
                    scale: start.scale,
                    offsetX: start.offsetX + dx,
                    offsetY: start.offsetY + dy,
                    rotation: start.rotation
                )
                frame.transform = CanvasGeometry.clampedTransform(
                    candidate,
                    imagePixelSize: imagePixelSize,
                    frameSize: frameSize
                )
            }
            .onEnded { _ in
                panStartTransform = nil
            }
    }

    /// Zoom (magnification) gesture to scale the photo within the crop window.
    /// Only active when the frame is selected and has a photo assigned.
    private func zoomGesture(frameSize: CGSize) -> some Gesture {
        MagnificationGesture()
            .onChanged { value in
                guard frame.assetID != nil, isSelected else { return }
                if zoomStartTransform == nil {
                    zoomStartTransform = frame.transform
                }
                guard let start = zoomStartTransform else { return }
                let candidate = PhotoTransform(
                    scale: start.scale * Double(value),
                    offsetX: start.offsetX,
                    offsetY: start.offsetY,
                    rotation: start.rotation
                )
                frame.transform = CanvasGeometry.clampedZoomTransform(
                    candidate,
                    imagePixelSize: imagePixelSize,
                    frameSize: frameSize
                )
            }
            .onEnded { _ in
                zoomStartTransform = nil
            }
    }

    // MARK: - Drop Handling

    private func handleDrop(items: [String], frameSize: CGSize) -> Bool {
        guard let uuidString = items.first,
              let assetID = UUID(uuidString: uuidString),
              let asset = assets.first(where: { $0.id == assetID })
        else { return false }

        frame.assetID = assetID
        // Apply default aspect-fill transform
        let imgSize = CGSize(width: CGFloat(asset.pixelWidth),
                             height: CGFloat(asset.pixelHeight))
        frame.transform = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: imgSize,
            frameSize: frameSize
        )
        return true
    }

    // MARK: - Helpers

    private var imagePixelSize: CGSize {
        guard let asset = assignedAsset else { return .zero }
        return CGSize(width: CGFloat(asset.pixelWidth),
                      height: CGFloat(asset.pixelHeight))
    }
}
