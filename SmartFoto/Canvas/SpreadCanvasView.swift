import SwiftUI
import AppKit

// MARK: - SpreadCanvasView

/// The main editing surface for one selected spread, showing the left page and
/// right page side by side with a gutter between them.
///
/// ### Layout
/// The two pages are laid out using a `GeometryReader` that computes the maximum
/// page size that fits in the available space while preserving the trim aspect
/// ratio. The pages are separated by a fixed gutter. Each page renders its
/// `BackgroundFill` and all `FrameView`s at positions derived from the page's
/// `LayoutTemplate` via `CanvasGeometry.frame(for:in:)`.
///
/// ### Guide overlay
/// When `showGuides` is `true`, bleed (red dashed) and safe-margin (blue dashed)
/// guide rectangles are drawn over each page using `BookSpec.bleed` and
/// `BookSpec.safeMargin` converted from inches to points at the current
/// display scale (points-per-inch = pagePointWidth / trimWidthInches).
///
/// ### Gesture strategy (SwiftUI chosen over AppKit)
/// Pan and zoom gestures are implemented entirely in SwiftUI (`DragGesture`,
/// `MagnificationGesture`) inside `FrameView`. A dedicated `NSViewRepresentable`
/// was considered but rejected: SwiftUI's gesture system handles simultaneous
/// recognition cleanly on macOS 14 with `simultaneousGesture`, and keeping
/// the implementation in SwiftUI avoids the coordinate-conversion boilerplate
/// required when bridging an `NSView` crop layer back to the model.
struct SpreadCanvasView: View {

    // MARK: - Inputs

    @Binding var document: SmartFotoDocument
    /// Index of the spread being edited within `document.project.spreads`.
    let spreadIndex: Int

    /// Binding to the currently selected frame ID (shared with parent).
    @Binding var selectedFrameID: UUID?

    /// Which page (left/right) is active for template switching, shared with the
    /// parent's keyboard handler and the template inspector.
    @Binding var selectedPageSide: PageSide

    /// Whether to show the bleed/safe-margin guide overlay.
    @State var showGuides: Bool = false

    @EnvironmentObject private var editor: DocumentEditor

    /// Photos from the last drop that didn't fit on the page (a page holds at
    /// most 16); drives the "not placed" alert.
    @State private var unplacedCount: Int = 0
    @State private var showUnplacedAlert: Bool = false

    // MARK: - Constants

    /// Gap between the two pages in display points.
    private let gutterWidth: CGFloat = 16
    /// Minimum canvas padding around the spread.
    private let canvasPadding: CGFloat = 24
    /// Shadow radius around each page.
    private let pageShadowRadius: CGFloat = 4

    // MARK: - Computed

    private var spread: Spread {
        document.project.spreads[spreadIndex]
    }

    private var spec: BookSpec { document.project.spec }

    private var trimSize: CGSize { spec.trimSize }

    // MARK: - Body

    var body: some View {
        GeometryReader { geo in
            let pageSize = computePageSize(available: geo.size)

            ZStack {
                // Canvas background
                Color(NSColor.underPageBackgroundColor)

                // Two-page spread, each page topped with a quick layout switcher.
                // A ZStack centres the spread, so no manual origin math is needed.
                HStack(alignment: .top, spacing: gutterWidth) {
                    pageColumn(page: spread.leftPage,  pageSize: pageSize, isLeft: true)
                    pageColumn(page: spread.rightPage, pageSize: pageSize, isLeft: false)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: $showGuides) {
                    Label("Guides", systemImage: "ruler")
                }
                .toggleStyle(.button)
                .help("Show bleed and safe-margin guides")
            }
        }
        .alert("Page is full", isPresented: $showUnplacedAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A page holds at most 16 photos, so \(unplacedCount) photo\(unplacedCount == 1 ? " wasn't" : "s weren't") placed. They're still in the Photos tray.")
        }
    }

    // MARK: - Page Column (layout bar + page)

    @ViewBuilder
    private func pageColumn(page: Page, pageSize: CGSize, isLeft: Bool) -> some View {
        // Layout switching now lives in the top `LayoutPickerBar`, so each column is
        // just the page itself.
        pageView(page: page, pageSize: pageSize, isLeft: isLeft)
    }

    // MARK: - Photo Drop Handling

    /// Handles photos dropped onto a frame, SmartAlbums-style:
    /// - dropping a single photo onto an **empty** cell fills just that cell;
    /// - dropping onto an **occupied** cell, or dropping several photos at once,
    ///   adds the photo(s) to the page and re-arranges the layout (1→2→3→4-up)
    ///   so you can build a multi-photo page by dragging one picture at a time.
    private func handlePhotoDrop(_ ids: [UUID], intoFrameIndex frameIndex: Int, isLeft: Bool) {
        guard !ids.isEmpty else { return }
        let page = isLeft ? spread.leftPage : spread.rightPage
        let targetOccupied = frameIndex < page.frames.count
            && page.frames[frameIndex].assetID != nil

        if ids.count == 1 && !targetOccupied {
            assign(ids[0], toFrameIndex: frameIndex, isLeft: isLeft)
        } else {
            autoArrange(adding: ids, isLeft: isLeft)
        }
    }

    /// Assigns a single photo to one existing cell. `.identity` is the aspect-fill
    /// baseline in the relative-zoom transform model, so the photo lands cropped
    /// to the frame (matching the PDF export).
    private func assign(_ id: UUID, toFrameIndex frameIndex: Int, isLeft: Bool) {
        guard spreadIndex < document.project.spreads.count,
              document.project.assets.contains(where: { $0.id == id }) else { return }
        editor.perform("Place Photo") {
            let binding = frameBinding(spreadSide: isLeft ? .left : .right, frameIndex: frameIndex)
            var frame = binding.wrappedValue
            frame.assetID = id
            let page = isLeft ? spread.leftPage : spread.rightPage
            let slotRect = page.normalizedSlotRect(frame.slotIndex, spacing: document.project.spacing)
                ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            frame.transform = smartTransform(assetID: id, slotRect: slotRect)
            binding.wrappedValue = frame
        }
    }

    /// Page aspect (width / height) for the current book trim.
    private var pageAspect: Double {
        let trim = spec.trimSize
        return trim.height > 0 ? Double(trim.width / trim.height) : 1.0
    }

    /// A focal-point-aware crop transform for a freshly-placed photo, so manual
    /// drops/auto-arrange keep faces in frame (matching auto-build). Falls back to
    /// `.identity` when the asset or its focal point is unknown.
    private func smartTransform(assetID: UUID, slotRect: CGRect) -> PhotoTransform {
        guard let asset = document.project.assets.first(where: { $0.id == assetID }) else { return .identity }
        let imageAspect = asset.pixelHeight > 0 ? Double(asset.pixelWidth) / Double(asset.pixelHeight) : 1.0
        let slotAspect = PhotoOrientation.slotAspect(slotRect, pageAspect: pageAspect)
        return SmartCrop.transform(focalPoint: asset.focalPoint, imageAspect: imageAspect, slotAspect: slotAspect)
    }

    /// Combines the photos already on the page with the newly dropped ones, picks
    /// an N-up layout for the total (capped at 16 cells), and fills the cells in
    /// order. Already-placed photos keep their crop/zoom (their transform is
    /// carried forward); newly added photos get the aspect-fill baseline. With the
    /// resolution-independent transform model a preserved transform stays valid at
    /// the new cell's size, so rearranging crops rather than re-fits.
    private func autoArrange(adding ids: [UUID], isLeft: Bool) {
        guard spreadIndex < document.project.spreads.count else { return }
        var overflow = 0
        editor.perform("Arrange Photos") {
            var page = isLeft ? spread.leftPage : spread.rightPage

            // Existing (asset, crop) pairs in slot order, then the new photos.
            var placed: [(id: UUID, transform: PhotoTransform)] = page.frames
                .compactMap { f in f.assetID.map { (id: $0, transform: f.transform) } }
            let existing = Set(placed.map { $0.id })
            let newIDs = Set(ids).subtracting(existing)
            for id in ids where !existing.contains(id) {
                placed.append((id: id, transform: .identity))
            }
            guard !placed.isEmpty else { return }

            overflow = max(0, placed.count - 16)
            let count = max(1, min(placed.count, 16))
            let template = LayoutTemplate.template(forPhotoCount: count)
            var frames = template.reflowedFrames(from: [])
            for (i, item) in placed.prefix(frames.count).enumerated() {
                frames[i].assetID = item.id
                if newIDs.contains(item.id) {
                    // Newly added photos get a focal-point-aware crop; existing photos
                    // keep the crop the user already set.
                    let rect = template.frameRects[safe: frames[i].slotIndex]
                        .map { document.project.spacing.respaced($0.cgRect) }
                        ?? CGRect(x: 0, y: 0, width: 1, height: 1)
                    frames[i].transform = smartTransform(assetID: item.id, slotRect: rect)
                } else {
                    frames[i].transform = item.transform
                }
            }
            page.templateID = template.id
            page.frames = frames
            page.customFrameRects = nil

            if isLeft { document.project.spreads[spreadIndex].leftPage = page }
            else      { document.project.spreads[spreadIndex].rightPage = page }
        }
        if overflow > 0 {
            unplacedCount = overflow
            showUnplacedAlert = true
        }
    }

    // MARK: - Unified Drop Routing (tray fill/arrange · frame move/swap)

    /// Routes a dropped `PhotoDragItem` onto a specific cell. Tray drags fill or
    /// auto-arrange; a drag from another placed photo moves or swaps.
    private func handleDrop(_ item: PhotoDragItem, intoFrameIndex frameIndex: Int, isLeft: Bool) {
        switch item.source {
        case .tray:
            handlePhotoDrop(item.assetIDs, intoFrameIndex: frameIndex, isLeft: isLeft)
        case let .frame(srcSpread, srcSide, srcIndex):
            moveOrSwap(fromSpread: srcSpread, fromSide: srcSide, fromIndex: srcIndex,
                       toSide: isLeft ? .left : .right, toIndex: frameIndex)
        }
    }

    /// Routes a drop that landed on the page background (between cells). Hit-tests
    /// the drop location against the cell rects; on a hit it behaves like a cell
    /// drop, otherwise a tray drag adds to the page (a frame drag on empty space is
    /// ignored).
    private func handlePageDrop(_ item: PhotoDragItem, at location: CGPoint,
                                pageSize: CGSize, isLeft: Bool) -> Bool {
        let page = isLeft ? spread.leftPage : spread.rightPage
        let bounds = CGRect(origin: .zero, size: pageSize)

        var hitIndex: Int?
        for (i, f) in page.frames.enumerated() {
            let normRect = page.normalizedSlotRect(f.slotIndex, spacing: document.project.spacing)
                ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            if CanvasGeometry.frame(for: normRect, in: bounds).contains(location) {
                hitIndex = i
                break
            }
        }

        if let idx = hitIndex {
            handleDrop(item, intoFrameIndex: idx, isLeft: isLeft)
        } else {
            switch item.source {
            case .tray:  autoArrange(adding: item.assetIDs, isLeft: isLeft)
            case .frame: return false   // dropping a placed photo on empty space: no-op
            }
        }
        return true
    }

    /// Moves or swaps a placed photo (asset + crop transform) between two cells of
    /// the current spread. Cross-spread drags are ignored (drags stay within a
    /// spread). Swapping when the destination is occupied keeps both photos.
    private func moveOrSwap(fromSpread: Int, fromSide: PageSide, fromIndex: Int,
                            toSide: PageSide, toIndex: Int) {
        guard fromSpread == spreadIndex,
              spreadIndex < document.project.spreads.count else { return }
        if fromSide == toSide && fromIndex == toIndex { return }

        editor.perform("Move Photo") {
            let srcBinding = frameBinding(spreadSide: spreadSide(fromSide), frameIndex: fromIndex)
            let dstBinding = frameBinding(spreadSide: spreadSide(toSide),  frameIndex: toIndex)
            var src = srcBinding.wrappedValue
            var dst = dstBinding.wrappedValue

            let movedAsset = src.assetID
            let movedTransform = src.transform
            src.assetID = dst.assetID
            src.transform = dst.assetID == nil ? .identity : dst.transform
            dst.assetID = movedAsset
            dst.transform = movedTransform

            srcBinding.wrappedValue = src
            dstBinding.wrappedValue = dst
        }
    }

    private func spreadSide(_ side: PageSide) -> SpreadSide {
        side == .left ? .left : .right
    }

    // MARK: - Page View

    @ViewBuilder
    private func pageView(page: Page, pageSize: CGSize, isLeft: Bool) -> some View {
        let pageDrawingBounds = CGRect(origin: .zero, size: pageSize)
        let bleedPts = CGFloat(spec.bleed) * pointsPerInch(pageSize: pageSize)
        let safePts  = CGFloat(spec.safeMargin) * pointsPerInch(pageSize: pageSize)

        ZStack(alignment: .topLeading) {
            // Page background fill
            pageBackground(fill: page.background, size: pageSize)

            // Photo frames
            ForEach(Array(page.frames.enumerated()), id: \.element.id) { fi, frame in
                let normRect = page.normalizedSlotRect(frame.slotIndex, spacing: document.project.spacing)
                    ?? CGRect(x: 0, y: 0, width: 1, height: 1)
                let frameRect = CanvasGeometry.frame(for: normRect, in: pageDrawingBounds)

                FrameView(
                    frameIndex: fi,
                    spreadIndex: spreadIndex,
                    pageSide: isLeft ? .left : .right,
                    frame: frameBinding(spreadSide: isLeft ? .left : .right, frameIndex: fi),
                    assets: document.project.assets,
                    document: document,
                    isSelected: selectedFrameID == frame.id,
                    onSelect: {
                        selectedFrameID = frame.id
                        selectedPageSide = isLeft ? .left : .right
                    },
                    onDropItem: { idx, item in
                        handleDrop(item, intoFrameIndex: idx, isLeft: isLeft)
                    }
                )
                .frame(width: frameRect.width, height: frameRect.height)
                .position(
                    x: frameRect.midX,
                    y: frameRect.midY
                )
            }

            // Text elements (read-only in M4)
            ForEach(page.texts) { text in
                textElementView(text: text, pageSize: pageSize)
            }

            // Guide overlay
            if showGuides {
                guideOverlay(pageDrawingBounds: pageDrawingBounds,
                             bleedPts: bleedPts, safePts: safePts)
            }
        }
        .frame(width: pageSize.width, height: pageSize.height)
        .background(Color.white) // ensure white page base
        .shadow(color: .black.opacity(0.15), radius: pageShadowRadius, x: 0, y: 2)
        // Clicking the page background deselects the frame but keeps this page
        // active, so ↑/↓ still switches templates for the page you clicked.
        .onTapGesture {
            selectedFrameID = nil
            selectedPageSide = isLeft ? .left : .right
        }
        // Page-level drop: catches drops in the gaps between cells (and anywhere
        // the per-frame target is missed) and routes them to the cell under the
        // cursor — or, on empty space, adds to the page. Fixes "only exact-cell
        // drops work".
        .dropDestination(for: String.self) { items, location in
            guard let item = PhotoDragItem.decode(items) else { return false }
            return handlePageDrop(item, at: location, pageSize: pageSize, isLeft: isLeft)
        }
    }

    // MARK: - Background Fill

    @ViewBuilder
    private func pageBackground(fill: BackgroundFill, size: CGSize) -> some View {
        switch fill {
        case .none:
            Color.white
                .frame(width: size.width, height: size.height)
        case .color(let hex):
            Color(hex: hex)
                .frame(width: size.width, height: size.height)
        }
    }

    // MARK: - Text Element (read-only)

    @ViewBuilder
    private func textElementView(text: TextElement, pageSize: CGSize) -> some View {
        let rect = text.rect.cgRect
        let displayRect = CanvasGeometry.frame(
            for: rect,
            in: CGRect(origin: .zero, size: pageSize)
        )
        let font = NSFont(name: text.fontName, size: CGFloat(text.fontSize))
            .map { Font($0) } ?? .system(size: CGFloat(text.fontSize))
        let alignment: TextAlignment = {
            switch text.alignment {
            case .leading:  return .leading
            case .center:   return .center
            case .trailing: return .trailing
            }
        }()

        Text(text.string)
            .font(font)
            .foregroundStyle(Color(hex: text.colorHex))
            .multilineTextAlignment(alignment)
            .frame(width: displayRect.width, height: displayRect.height,
                   alignment: swiftUIAlignment(from: text.alignment))
            .position(x: displayRect.midX, y: displayRect.midY)
            .allowsHitTesting(false)
    }

    // MARK: - Guide Overlay

    @ViewBuilder
    private func guideOverlay(
        pageDrawingBounds: CGRect,
        bleedPts: CGFloat,
        safePts: CGFloat
    ) -> some View {
        let (bleedRect, safeRect) = CanvasGeometry.guideRects(
            pageDrawingBounds: pageDrawingBounds,
            bleedPoints: bleedPts,
            safeMarginPoints: safePts
        )
        ZStack {
            // Bleed guide (red dashed, extends outside the page trim area)
            // We render it clipped to the canvas but offset negatively
            Rectangle()
                .strokeBorder(
                    Color.red.opacity(0.7),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
                .frame(width: bleedRect.width, height: bleedRect.height)
                .position(x: bleedRect.midX, y: bleedRect.midY)
                .allowsHitTesting(false)

            // Safe-margin guide (blue dashed, inside the trim area)
            Rectangle()
                .strokeBorder(
                    Color.blue.opacity(0.7),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
                .frame(width: safeRect.width, height: safeRect.height)
                .position(x: safeRect.midX, y: safeRect.midY)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Layout Helpers

    /// Computes the display size of a single page given the available canvas area.
    private func computePageSize(available: CGSize) -> CGSize {
        // Total spread width = 2 pages + 1 gutter. (Layout switching moved to the
        // top LayoutPickerBar, so no per-column bar allowance is needed.)
        let usableWidth  = available.width  - canvasPadding * 2 - gutterWidth
        let usableHeight = available.height - canvasPadding * 2

        let trimW = trimSize.width
        let trimH = trimSize.height
        guard trimW > 0, trimH > 0 else {
            return CGSize(width: usableWidth / 2, height: usableHeight)
        }

        // Scale so both pages fit side-by-side
        let scaleByWidth  = (usableWidth / 2) / CGFloat(trimW)
        let scaleByHeight = usableHeight / CGFloat(trimH)
        let scale = min(scaleByWidth, scaleByHeight)

        return CGSize(
            width:  CGFloat(trimW) * scale,
            height: CGFloat(trimH) * scale
        )
    }

    /// Points per inch at the current display scale (used for guide conversion).
    private func pointsPerInch(pageSize: CGSize) -> CGFloat {
        let trimW = CGFloat(trimSize.width)
        guard trimW > 0 else { return 72 }
        return pageSize.width / trimW
    }

    // MARK: - Binding helpers

    private enum SpreadSide { case left, right }

    /// Returns a `Binding<PhotoFrame>` into the correct page of the document.
    ///
    /// The getter/setter are bounds-checked: a template change (e.g. 4-up → 1-up)
    /// can shrink a page's `frames` array while SwiftUI is still evaluating the
    /// previous `ForEach` body, so a stale `frameIndex` (or a `spreadIndex` whose
    /// spread was deleted) must not index out of range and crash. Out-of-range
    /// reads return a throwaway empty frame; writes are dropped.
    private func frameBinding(spreadSide: SpreadSide, frameIndex: Int) -> Binding<PhotoFrame> {
        Binding(
            get: {
                guard spreadIndex < document.project.spreads.count else {
                    return PhotoFrame.makeEmpty(slotIndex: frameIndex)
                }
                let spread = document.project.spreads[spreadIndex]
                let frames = spreadSide == .left ? spread.leftPage.frames : spread.rightPage.frames
                guard frameIndex < frames.count else {
                    return PhotoFrame.makeEmpty(slotIndex: frameIndex)
                }
                return frames[frameIndex]
            },
            set: { newValue in
                guard spreadIndex < document.project.spreads.count else { return }
                switch spreadSide {
                case .left:
                    guard frameIndex < document.project.spreads[spreadIndex].leftPage.frames.count else { return }
                    document.project.spreads[spreadIndex].leftPage.frames[frameIndex] = newValue
                case .right:
                    guard frameIndex < document.project.spreads[spreadIndex].rightPage.frames.count else { return }
                    document.project.spreads[spreadIndex].rightPage.frames[frameIndex] = newValue
                }
            }
        )
    }

    // MARK: - SwiftUI alignment helper

    private func swiftUIAlignment(from value: TextAlignmentValue) -> Alignment {
        switch value {
        case .leading:  return .topLeading
        case .center:   return .top
        case .trailing: return .topTrailing
        }
    }
}

// MARK: - Safe subscript for Array

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Color(hex:)

