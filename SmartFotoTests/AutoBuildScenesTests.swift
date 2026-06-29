import XCTest
@testable import SmartFoto

final class AutoBuildScenesTests: XCTestCase {
    private func asset(_ name: String, day: Int, score: Double) -> ScoredAsset {
        ScoredAsset(assetID: UUID(),
                    captureDate: Date(timeIntervalSince1970: TimeInterval(day * 86_400)),
                    score: score, name: name)
    }

    func testDateOrderGroupsIntoScenes() {
        var o = AutoLayoutOptions.default
        o.sortOrder = .date
        let scored = [asset("a", day: 0, score: 0.5), asset("b", day: 0, score: 0.9),
                      asset("c", day: 5, score: 0.3)]
        let scenes = AutoBuildService.makeScenes(scored, options: o)
        XCTAssertEqual(scenes.count, 2, "two days → two scenes")
    }

    func testNameOrderIsSingleSortedScene() {
        var o = AutoLayoutOptions.default
        o.sortOrder = .name
        let scored = [asset("c", day: 0, score: 0.1), asset("a", day: 9, score: 0.1),
                      asset("b", day: 3, score: 0.1)]
        let scenes = AutoBuildService.makeScenes(scored, options: o)
        XCTAssertEqual(scenes.count, 1)
        XCTAssertEqual(scenes[0].map { $0.name }, ["a", "b", "c"])
    }

    func testQualityOrderIsSingleDescendingScene() {
        var o = AutoLayoutOptions.default
        o.sortOrder = .quality
        let scored = [asset("x", day: 0, score: 0.2), asset("y", day: 0, score: 0.9),
                      asset("z", day: 0, score: 0.5)]
        let scenes = AutoBuildService.makeScenes(scored, options: o)
        XCTAssertEqual(scenes.count, 1)
        XCTAssertEqual(scenes[0].map { $0.name }, ["y", "z", "x"])
    }
}
