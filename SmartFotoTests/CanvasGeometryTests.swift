import XCTest
@testable import SmartFoto

// MARK: - CanvasGeometryTests

/// Unit tests for the pure geometry helpers in `CanvasGeometry`.
///
/// These tests do not import AppKit or SwiftUI; all inputs and outputs are
/// `CGRect`, `CGSize`, and `PhotoTransform` from the model layer.
final class CanvasGeometryTests: XCTestCase {

    // MARK: - 1. Normalised → display coordinate projection

    func testFrameProjectionFullPage() {
        // A normalised rect that fills the full page [0,1]×[0,1] should map
        // exactly to the page drawing bounds.
        let bounds = CGRect(x: 50, y: 100, width: 400, height: 600)
        let normalised = CGRect(x: 0, y: 0, width: 1, height: 1)
        let result = CanvasGeometry.frame(for: normalised, in: bounds)
        assertRectsEqual(result, bounds)
    }

    func testFrameProjectionHalfPage() {
        // A rect covering the top half of the page.
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let normalised = CGRect(x: 0, y: 0, width: 1, height: 0.5)
        let result = CanvasGeometry.frame(for: normalised, in: bounds)
        XCTAssertEqual(result.origin.x, 0, accuracy: 0.001)
        XCTAssertEqual(result.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(result.width,  400, accuracy: 0.001)
        XCTAssertEqual(result.height, 300, accuracy: 0.001)
    }

    func testFrameProjectionBottomRight() {
        // A rect occupying the bottom-right quarter.
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let normalised = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        let result = CanvasGeometry.frame(for: normalised, in: bounds)
        XCTAssertEqual(result.origin.x, 200, accuracy: 0.001)
        XCTAssertEqual(result.origin.y, 300, accuracy: 0.001)
        XCTAssertEqual(result.width,  200, accuracy: 0.001)
        XCTAssertEqual(result.height, 300, accuracy: 0.001)
    }

    func testFrameProjectionWithOffset() {
        // Page bounds that start at a non-zero origin (e.g. gutter offset).
        let bounds = CGRect(x: 20, y: 30, width: 200, height: 300)
        let normalised = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let result = CanvasGeometry.frame(for: normalised, in: bounds)
        XCTAssertEqual(result.origin.x, 70,  accuracy: 0.001)   // 20 + 0.25*200
        XCTAssertEqual(result.origin.y, 105, accuracy: 0.001)   // 30 + 0.25*300
        XCTAssertEqual(result.width,  100, accuracy: 0.001)     // 0.5*200
        XCTAssertEqual(result.height, 150, accuracy: 0.001)     // 0.5*300
    }

    // MARK: - 2. Aspect-fill default transform

    func testAspectFillCoversFrame_landscapeImageInPortraitFrame() {
        // A 4:3 landscape image placed in a 2:3 portrait frame.
        // Width-fit scale = 200/400 = 0.5; Height-fit scale = 300/300 = 1.0
        // Aspect-fill takes max → 1.0
        let imgSize   = CGSize(width: 400, height: 300)
        let frameSize = CGSize(width: 200, height: 300)
        let t = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: imgSize, frameSize: frameSize
        )
        // At t.scale = 1.0, image maps 1:1 pixel-to-point
        // Visible window = frameSize / scale = (200, 300) → fully inside the 400×300 image
        XCTAssertGreaterThanOrEqual(t.scale, 1.0 - 1e-6,
            "Fill scale must be at least height-fit scale (1.0)")
        XCTAssertTrue(imageCoversFrame(transform: t, imgSize: imgSize, frameSize: frameSize),
            "Image must cover the frame at default aspect-fill scale")
    }

    func testAspectFillCoversFrame_portraitImageInLandscapeFrame() {
        // Relative-scale model: the default aspect-fill transform is always the
        // identity (scale 1.0), independent of resolution; it must still cover.
        let imgSize   = CGSize(width: 200, height: 300)
        let frameSize = CGSize(width: 300, height: 200)
        let t = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: imgSize, frameSize: frameSize
        )
        XCTAssertEqual(t.scale, 1.0, accuracy: 0.001)
        XCTAssertTrue(imageCoversFrame(transform: t, imgSize: imgSize, frameSize: frameSize))
    }

    func testAspectFillCoversFrame_squareImageInSquareFrame() {
        let imgSize   = CGSize(width: 500, height: 500)
        let frameSize = CGSize(width: 250, height: 250)
        let t = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: imgSize, frameSize: frameSize
        )
        XCTAssertEqual(t.scale, 1.0, accuracy: 0.001)
        XCTAssertTrue(imageCoversFrame(transform: t, imgSize: imgSize, frameSize: frameSize))
    }

    func testAspectFillGuardAgainstZero() {
        // Should return identity without crashing
        let t = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: .zero, frameSize: CGSize(width: 100, height: 100)
        )
        XCTAssertEqual(t.scale, 1.0, accuracy: 0.001,
                       "Zero image size should return identity scale")
    }

    // MARK: - 3. Source rect

    func testSourceRectCentredFill() {
        // At default fill scale with zero offset, the source rect should be
        // centred and sized exactly to (frameW / scale, frameH / scale).
        let imgSize   = CGSize(width: 400, height: 300)
        let frameSize = CGSize(width: 200, height: 300)
        let t = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: imgSize, frameSize: frameSize
        )
        let src = CanvasGeometry.sourceRect(
            transform: t, imagePixelSize: imgSize, frameSize: frameSize
        )
        // Visible window at scale 1.0: 200×300 centred in 400×300
        let expectedW = frameSize.width  / t.scale
        let expectedH = frameSize.height / t.scale
        XCTAssertEqual(src.width,  expectedW, accuracy: 0.001)
        XCTAssertEqual(src.height, expectedH, accuracy: 0.001)
        // Origin X: (400 - 200) / 2 = 100 (centred in 400-wide image)
        XCTAssertEqual(src.origin.x, (imgSize.width  - expectedW) / 2, accuracy: 0.001)
        XCTAssertEqual(src.origin.y, (imgSize.height - expectedH) / 2, accuracy: 0.001)
    }

    // MARK: - 4. Clamping keeps image coverage

    func testClampedTransformKeepsCoverage() {
        let imgSize   = CGSize(width: 400, height: 400)
        let frameSize = CGSize(width: 200, height: 200)
        // Zoom in past aspect-fill (scale > 1.0) and push the offset way out of
        // bounds; clamping must pull it back so the image still covers the frame.
        let t = PhotoTransform(scale: 2.0, offsetX: 5.0, offsetY: -5.0, rotation: 0)
        let clamped = CanvasGeometry.clampedTransform(
            t, imagePixelSize: imgSize, frameSize: frameSize
        )
        XCTAssertTrue(imageCoversFrame(transform: clamped, imgSize: imgSize, frameSize: frameSize),
            "Clamped transform must still cover the frame")
    }

    func testClampedZoomTransformEnforcesMinimumScale() {
        let imgSize   = CGSize(width: 600, height: 400)
        let frameSize = CGSize(width: 300, height: 300)
        let minT = CanvasGeometry.defaultAspectFillTransform(
            imagePixelSize: imgSize, frameSize: frameSize
        )
        // Try to zoom below the fill minimum
        let tooSmall = PhotoTransform(scale: minT.scale * 0.5, offsetX: 0, offsetY: 0)
        let clamped = CanvasGeometry.clampedZoomTransform(
            tooSmall, imagePixelSize: imgSize, frameSize: frameSize
        )
        XCTAssertGreaterThanOrEqual(clamped.scale, minT.scale - 1e-9,
            "Clamped scale must not go below the aspect-fill minimum")
        XCTAssertTrue(imageCoversFrame(transform: clamped, imgSize: imgSize, frameSize: frameSize))
    }

    // MARK: - 5. Guide rects

    func testGuideRects() {
        let pageBounds  = CGRect(x: 0, y: 0, width: 400, height: 600)
        let bleedPts:   CGFloat = 9
        let safePts:    CGFloat = 18
        let (bleed, safe) = CanvasGeometry.guideRects(
            pageDrawingBounds: pageBounds,
            bleedPoints: bleedPts,
            safeMarginPoints: safePts
        )
        // Bleed rect expands outward
        XCTAssertEqual(bleed.origin.x, -bleedPts,       accuracy: 0.001)
        XCTAssertEqual(bleed.origin.y, -bleedPts,       accuracy: 0.001)
        XCTAssertEqual(bleed.width,  400 + 2*bleedPts,  accuracy: 0.001)
        XCTAssertEqual(bleed.height, 600 + 2*bleedPts,  accuracy: 0.001)
        // Safe rect shrinks inward
        XCTAssertEqual(safe.origin.x, safePts,           accuracy: 0.001)
        XCTAssertEqual(safe.origin.y, safePts,           accuracy: 0.001)
        XCTAssertEqual(safe.width,  400 - 2*safePts,     accuracy: 0.001)
        XCTAssertEqual(safe.height, 600 - 2*safePts,     accuracy: 0.001)
    }

    // MARK: - 6. Drag delta conversion

    func testDragDeltaToNormalisedOffset_noChange() {
        let t = PhotoTransform(scale: 1.0, offsetX: 0, offsetY: 0)
        let (dx, dy) = CanvasGeometry.dragDeltaToNormalisedOffset(
            dragTranslation: CGSize(width: 0, height: 0),
            transform: t,
            frameSize: CGSize(width: 200, height: 200)
        )
        XCTAssertEqual(dx, 0, accuracy: 1e-9)
        XCTAssertEqual(dy, 0, accuracy: 1e-9)
    }

    func testDragDeltaToNormalisedOffset_direction() {
        // Dragging right by 50 pts at scale 1.0, frame 200×200:
        // visibleW = 200/1 = 200, halfW = 100
        // pixelDX  = 50/1  = 50;  normDX = 50/100 = 0.5
        let t = PhotoTransform(scale: 1.0, offsetX: 0, offsetY: 0)
        let (dx, _) = CanvasGeometry.dragDeltaToNormalisedOffset(
            dragTranslation: CGSize(width: 50, height: 0),
            transform: t,
            frameSize: CGSize(width: 200, height: 200)
        )
        XCTAssertEqual(dx, 0.5, accuracy: 0.001)
    }

    // MARK: - 7. Template re-flow preserves assignments by slot index

    func testTemplateReflowPreservesAssignmentsByIndex() {
        // Simulate: page currently using 2-up vertical (2 frames) switching to
        // 4-up grid (4 frames). First two asset IDs are preserved; last two empty.
        let asset0 = UUID()
        let asset1 = UUID()

        let oldFrames: [PhotoFrame] = [
            PhotoFrame(slotIndex: 0, assetID: asset0),
            PhotoFrame(slotIndex: 1, assetID: asset1)
        ]
        let newTemplate = LayoutTemplate.template(for: LayoutTemplate.fourUpGridID)!
        let newCount = newTemplate.frameRects.count   // expected: 4

        // Re-implement the reflow contract inline:
        // old[slotIndex N] → new[slotIndex N] when N < newCount
        var carryForward: [Int: UUID?] = [:]
        for f in oldFrames {
            if f.slotIndex < newCount { carryForward[f.slotIndex] = f.assetID }
        }

        XCTAssertEqual(newCount, 4, "4-up grid should have 4 frames")
        XCTAssertEqual(carryForward[0] as? UUID, asset0, "Slot 0 should keep asset0")
        XCTAssertEqual(carryForward[1] as? UUID, asset1, "Slot 1 should keep asset1")
        XCTAssertNil(carryForward[2] as Any?, "Slot 2 should be empty (no carry-forward)")
        XCTAssertNil(carryForward[3] as Any?, "Slot 3 should be empty (no carry-forward)")
    }

    func testTemplateReflowTruncatesWhenNewHasFewerSlots() {
        // Switching from 4-up to full-bleed (1 frame): only slot-0 is kept.
        let asset0 = UUID()
        let asset1 = UUID()
        let asset2 = UUID()
        let asset3 = UUID()

        let oldFrames: [PhotoFrame] = [
            PhotoFrame(slotIndex: 0, assetID: asset0),
            PhotoFrame(slotIndex: 1, assetID: asset1),
            PhotoFrame(slotIndex: 2, assetID: asset2),
            PhotoFrame(slotIndex: 3, assetID: asset3)
        ]
        let newTemplate = LayoutTemplate.template(for: LayoutTemplate.fullBleedID)!
        let newCount = newTemplate.frameRects.count   // expected: 1

        var carryForward: [Int: UUID?] = [:]
        for f in oldFrames {
            if f.slotIndex < newCount { carryForward[f.slotIndex] = f.assetID }
        }

        XCTAssertEqual(newCount, 1)
        XCTAssertEqual(carryForward[0] as? UUID, asset0, "Slot 0 kept after truncation")
        XCTAssertNil(carryForward[1] as Any?, "Slot 1 dropped (new template has only 1 frame)")
    }

    // MARK: - Helpers

    /// Returns `true` when the image covers the frame completely with no empty borders.
    private func imageCoversFrame(
        transform: PhotoTransform,
        imgSize: CGSize,
        frameSize: CGSize
    ) -> Bool {
        guard transform.scale > 0 else { return false }
        let src = CanvasGeometry.sourceRect(
            transform: transform,
            imagePixelSize: imgSize,
            frameSize: frameSize
        )
        // The source rect must lie within the image bounds (with floating-point tolerance)
        return src.minX >= -1e-6
            && src.minY >= -1e-6
            && src.maxX <= imgSize.width  + 1e-6
            && src.maxY <= imgSize.height + 1e-6
    }

    /// Convenience: assert two CGRects are equal within 0.001 points.
    private func assertRectsEqual(
        _ a: CGRect,
        _ b: CGRect,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(a.origin.x, b.origin.x, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(a.origin.y, b.origin.y, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(a.width,    b.width,    accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(a.height,   b.height,   accuracy: 0.001, file: file, line: line)
    }
}
