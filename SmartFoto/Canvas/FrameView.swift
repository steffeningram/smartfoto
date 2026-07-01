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

    /// The document's undo/redo coordinator, used to coalesce pan/zoom gestures
    /// into single undo steps.
    @EnvironmentObject private var editor: DocumentEditor

    // MARK: - Inputs

    /// The index of this frame within the page's `frames` array (not `slotIndex`).
    let frameIndex: Int
    /// The spread this frame belongs to (used to tag drags for move/swap).
    let spreadIndex: Int
    /// Which page of the spread this frame is on (used to tag drags for move/swap).
    let pageSide: PageSide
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
    /// Called when a photo drag is dropped on this frame. The parent fills/arranges
    /// (tray source) or moves/swaps (frame source) based on `item.source`.
    let onDropItem: (_ frameIndex: Int, _ item: PhotoDragItem) -> Void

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
            let base = ZStack {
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
            // Drop target: a PhotoDragItem (tray fill/arrange, or frame move/swap).
            .dropDestination(for: String.self) { items, _ in
                handleDrop(items: items)
            } isTargeted: { targeted in
                isDragOver = targeted
            }

            // Gestures and dragging are mutually exclusive, and must be attached
            // conditionally: an always-present pan `DragGesture` would swallow the
            // drag and stop `.draggable` from ever starting.
            if isSelected {
                // Selected: drag pans the crop, magnify zooms.
                base
                    .gesture(panGesture(frameSize: frameSize))
                    .gesture(zoomGesture(frameSize: frameSize))
            } else if frame.assetID != nil {
                // Unselected + occupied: drag the photo to move/swap onto another
                // cell (or back to the tray to remove it).
                base.draggable(dragItem.encoded) { dragPreview }
            } else {
                base
            }
        }
    }

    // MARK: - Drag payload / preview

    /// The drag payload tagging this placed photo's location for move/swap.
    private var dragItem: PhotoDragItem {
        PhotoDragItem.frame(
            assetID: frame.assetID ?? UUID(),
            spreadIndex: spreadIndex,
            side: pageSide,
            frameIndex: frameIndex
        )
    }

    /// Thumbnail shown under the cursor while dragging a placed photo.
    @ViewBuilder
    private var dragPreview: some View {
        if let nsImage = image {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFill()
                .frame(width: 80, height: 80)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.3))
                .frame(width: 80, height: 80)
        }
    }

    // MARK: - Subviews

    /// The photo rendered with the current PhotoTransform via scale+offset.
    @ViewBuilder
    private func photoContent(frameSize: CGSize) -> some View {
        if let nsImage = image {
            let t = frame.transform
            // `t.scale` is a RELATIVE zoom where 1.0 == aspect-fill. SwiftUI's
            // `.scaledToFill()` already produces that fill baseline, so we apply
            // `t.scale` directly as the extra zoom. Offsets are a fraction of the
            // half-frame, matching `CanvasGeometry.sourceRect`, so the on-screen
            // crop matches the PDF export exactly at any window size.
            let extraScale = CGFloat(t.scale)
            // Offset in points from center.
            let offsetX = CGFloat(t.offsetX) * frameSize.width  / 2.0
            let offsetY = CGFloat(t.offsetY) * frameSize.height / 2.0

            // Color.clear takes exactly the frame size; the overlaid image fills
            // it (.scaledToFill), the zoom/offset are applied, and .clipped()
            // crops to the cell. Anchoring to Color.clear guarantees the clip is
            // the frame bounds, not the (overflowing) image's own size.
            Color.clear
                .overlay(
                    Image(nsImage: nsImage)
                        .resizable()
                        .scaledToFill()
                        .scaleEffect(extraScale)
                        .offset(x: offsetX, y: offsetY)
                )
                .clipped()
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
                    editor.beginInteraction("Move Photo")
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
                editor.endInteraction()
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
                    editor.beginInteraction("Zoom Photo")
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
                editor.endInteraction()
            }
    }

    // MARK: - Drop Handling

    /// Decodes the dropped payload into a `PhotoDragItem` and hands it to the parent,
    /// which fills/arranges (tray source) or moves/swaps (frame source).
    private func handleDrop(items: [String]) -> Bool {
        guard let item = PhotoDragItem.decode(items) else { return false }
        onDropItem(frameIndex, item)
        return true
    }

    // MARK: - Helpers

    private var imagePixelSize: CGSize {
        guard let asset = assignedAsset else { return .zero }
        return CGSize(width: CGFloat(asset.pixelWidth),
                      height: CGFloat(asset.pixelHeight))
    }
}
