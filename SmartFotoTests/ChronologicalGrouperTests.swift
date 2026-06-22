import XCTest
@testable import SmartFoto

final class ChronologicalGrouperTests: XCTestCase {

    private func asset(_ secondsFromNow: TimeInterval?, score: Double = 0.5) -> ScoredAsset {
        ScoredAsset(assetID: UUID(),
                    captureDate: secondsFromNow.map { Date(timeIntervalSince1970: $0) },
                    score: score)
    }

    func testSplitsOnLargeGap() {
        let items = [asset(0), asset(60), asset(120),
                     asset(5000), asset(5060)]
        let scenes = ChronologicalGrouper.cluster(items, gapSeconds: 30 * 60)
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(scenes[0].count, 3)
        XCTAssertEqual(scenes[1].count, 2)
    }

    func testSortsByDateBeforeClustering() {
        let items = [asset(5000), asset(0), asset(60)]
        let scenes = ChronologicalGrouper.cluster(items, gapSeconds: 30 * 60)
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(scenes[0].count, 2)
        XCTAssertEqual(scenes[1].count, 1)
    }

    func testNilDatesFormTrailingScene() {
        let items = [asset(0), asset(60), asset(nil), asset(nil)]
        let scenes = ChronologicalGrouper.cluster(items, gapSeconds: 30 * 60)
        XCTAssertEqual(scenes.count, 2)
        XCTAssertEqual(scenes.last?.count, 2)
        XCTAssertNil(scenes.last?.first?.captureDate)
    }

    func testEmptyInputProducesNoScenes() {
        XCTAssertTrue(ChronologicalGrouper.cluster([], gapSeconds: 1800).isEmpty)
    }
}
