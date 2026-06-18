import XCTest
@testable import SmartFoto

/// Tests for the count-matched template cycling (↑/↓) and crop-preserving
/// `Page.applyTemplate`, plus `Page.photoCount`.
final class LayoutCyclingTests: XCTestCase {

    // MARK: - photoCount

    func testPhotoCountCountsOnlyAssignedFrames() {
        var page = Page.makeBlank(templateID: LayoutTemplate.fourUpGridID)
        XCTAssertEqual(page.photoCount, 0)
        page.frames[0].assetID = UUID()
        page.frames[2].assetID = UUID()
        XCTAssertEqual(page.photoCount, 2)
    }

    // MARK: - cycle

    func testCycleStaysWithinMatchingSlotCount() {
        // Two photos → all candidates must have exactly 2 slots.
        let next = LayoutTemplate.cycle(fromID: LayoutTemplate.twoUpVerticalID, photoCount: 2, by: 1)
        XCTAssertEqual(next.slotCount, 2)
        XCTAssertNotEqual(next.id, LayoutTemplate.twoUpVerticalID,
                          "There are multiple 2-photo templates, so +1 should move.")
    }

    func testCycleWrapsAroundForwardAndBackward() {
        let count = 2
        let candidates = LayoutTemplate.builtIn.filter { $0.slotCount == count }
        XCTAssertGreaterThanOrEqual(candidates.count, 2, "Need >=2 candidates to test wrap.")

        // Walking forward `candidates.count` steps returns to start.
        var id = candidates[0].id
        for _ in 0..<candidates.count {
            id = LayoutTemplate.cycle(fromID: id, photoCount: count, by: 1).id
        }
        XCTAssertEqual(id, candidates[0].id, "Full forward loop should return to start.")

        // Backward from the first candidate wraps to the last.
        let back = LayoutTemplate.cycle(fromID: candidates[0].id, photoCount: count, by: -1)
        XCTAssertEqual(back.id, candidates.last?.id)
    }

    func testCycleFromUnmatchedTemplateStartsAtFirstCandidate() {
        // Current template has 4 slots but the page only has 2 photos: the 4-up id
        // is not among the 2-slot candidates, so cycling starts from index 0.
        let candidates = LayoutTemplate.builtIn.filter { $0.slotCount == 2 }
        let result = LayoutTemplate.cycle(fromID: LayoutTemplate.fourUpGridID, photoCount: 2, by: 1)
        // index 0 + 1 → candidates[1]
        XCTAssertEqual(result.id, candidates[1].id)
    }

    func testCycleZeroPhotosTreatedAsSingleSlot() {
        let result = LayoutTemplate.cycle(fromID: LayoutTemplate.fullBleedID, photoCount: 0, by: 1)
        XCTAssertEqual(result.slotCount, 1)
    }

    // MARK: - applyTemplate

    func testApplyTemplatePreservesPhotosAndCropsBySlot() {
        var page = Page.makeBlank(templateID: LayoutTemplate.twoUpVerticalID)
        let a0 = UUID(), a1 = UUID()
        page.frames[0].assetID = a0
        page.frames[0].transform = PhotoTransform(scale: 1.8, offsetX: 0.3, offsetY: -0.2)
        page.frames[1].assetID = a1

        let target = LayoutTemplate.template(for: LayoutTemplate.fourUpGridID)!
        page.applyTemplate(target)

        XCTAssertEqual(page.templateID, LayoutTemplate.fourUpGridID)
        XCTAssertEqual(page.frames.count, 4)
        XCTAssertEqual(page.frames[0].assetID, a0)
        XCTAssertEqual(page.frames[1].assetID, a1)
        XCTAssertEqual(page.frames[0].transform.scale, 1.8, accuracy: 1e-9)
        XCTAssertEqual(page.frames[0].transform.offsetX, 0.3, accuracy: 1e-9)
        XCTAssertNil(page.frames[2].assetID)
        XCTAssertNil(page.frames[3].assetID)
    }
}
