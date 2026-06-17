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

    /// Whether to show the bleed/safe-margin guide overlay.
    @State var showGuides: Bool = false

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
            let spreadOrigin = computeSpreadOrigin(available: geo.size, pageSize: pageSize)

            ZStack {
                // Canvas background
                Color(NSColor.underPageBackgroundColor)

                // Two-page spread
                HStack(spacing: gutterWidth) {
                    pageView(
                        page: spread.leftPage,
                        pageSize: pageSize,
                        isLeft: true
                    )
                    pageView(
                        page: spread.rightPage,
                        pageSize: pageSize,
                        isLeft: false
                    )
                }
                .position(
                    x: spreadOrigin.x + (pageSize.width * 2 + gutterWidth) / 2,
                    y: spreadOrigin.y + pageSize.height / 2
                )
            }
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
    }

    // MARK: - Page View

    @ViewBuilder
    private func pageView(page: Page, pageSize: CGSize, isLeft: Bool) -> some View {
        let pageDrawingBounds = CGRect(origin: .zero, size: pageSize)
        let template = LayoutTemplate.template(for: page.templateID)
        let bleedPts = CGFloat(spec.bleed) * pointsPerInch(pageSize: pageSize)
        let safePts  = CGFloat(spec.safeMargin) * pointsPerInch(pageSize: pageSize)

        ZStack(alignment: .topLeading) {
            // Page background fill
            pageBackground(fill: page.background, size: pageSize)

            // Photo frames
            ForEach(Array(page.frames.enumerated()), id: \.element.id) { fi, frame in
                let normRect = template?.frameRects[safe: frame.slotIndex]?.cgRect
                    ?? CGRect(x: 0, y: 0, width: 1, height: 1)
                let frameRect = CanvasGeometry.frame(for: normRect, in: pageDrawingBounds)

                FrameView(
                    frameIndex: fi,
                    frame: frameBinding(spreadSide: isLeft ? .left : .right, frameIndex: fi),
                    assets: document.project.assets,
                    document: document,
                    isSelected: selectedFrameID == frame.id,
                    onSelect: { selectedFrameID = frame.id }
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
        // Deselect frame when clicking the page background
        .onTapGesture {
            selectedFrameID = nil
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
        // Total spread width = 2 pages + 1 gutter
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

    /// Returns the top-left origin of the spread (left page) within the canvas.
    private func computeSpreadOrigin(available: CGSize, pageSize: CGSize) -> CGPoint {
        let spreadWidth  = pageSize.width * 2 + gutterWidth
        let spreadHeight = pageSize.height
        let x = (available.width  - spreadWidth)  / 2
        let y = (available.height - spreadHeight) / 2
        return CGPoint(x: max(canvasPadding, x), y: max(canvasPadding, y))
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

private extension Color {
    /// Creates a SwiftUI `Color` from a CSS-style hex string (e.g. `"#FF5733"`).
    /// Supports 6-character hex with or without a leading `#`.
    init(hex: String) {
        let cleaned = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r = Double((value & 0xFF0000) >> 16) / 255.0
        let g = Double((value & 0x00FF00) >>  8) / 255.0
        let b = Double( value & 0x0000FF       ) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
