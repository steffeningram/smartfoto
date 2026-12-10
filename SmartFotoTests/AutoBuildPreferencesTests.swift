import XCTest
@testable import SmartFoto

final class AutoBuildPreferencesTests: XCTestCase {

    func testRoundTripsThroughTheProject() throws {
        var prefs = AutoBuildPreferences()
        prefs.allowedPageSizes = [1, 4, 9]
        prefs.targetPageCount = 60
        prefs.similarPhotos = 0.6
        prefs.sortOrder = .quality
        prefs.heroPages = false
        prefs.fillCover = false
        var project = BookProject.new(spec: BookSpec())
        project.autoBuildSettings = prefs

        let back = try JSONDecoder().decode(BookProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(back.autoBuildSettings, prefs)
    }

    func testOlderProjectHasNoSettings() throws {
        var json = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(BookProject.new(spec: BookSpec()))) as! [String: Any]
        json.removeValue(forKey: "autoBuildSettings")
        let back = try JSONDecoder().decode(BookProject.self,
                                            from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(back.autoBuildSettings)
    }

    func testMissingAndUnknownValuesFallBackToDefaults() throws {
        let json = #"{"sortOrder":"shuffle","duplicates":"aggressive","allowedPageSizes":[0],"heroPages":false}"#
        let prefs = try JSONDecoder().decode(AutoBuildPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(prefs.sortOrder, .date)
        XCTAssertEqual(prefs.similarPhotos, SimilarPhotos.default)
        XCTAssertEqual(prefs.allowedPageSizes, [1, 2, 3, 4])
        XCTAssertNil(prefs.targetPageCount)
        XCTAssertFalse(prefs.heroPages)
        XCTAssertTrue(prefs.fillCover)
    }

    func testOptionsCarryEverySetting() {
        var prefs = AutoBuildPreferences()
        prefs.allowedPageSizes = [9, 1, 4]
        prefs.targetPageCount = 40
        prefs.similarPhotos = 0.4
        prefs.heroPages = false
        let o = prefs.options()
        XCTAssertEqual(o.allowedPageSizes, [1, 4, 9])
        XCTAssertEqual(o.targetPageCount, 40)
        XCTAssertEqual(o.duplicateDistanceThreshold, 0.4)
        XCTAssertFalse(o.heroPages)
        XCTAssertTrue(o.fillCover)
    }

    func testOlderLevelsMigrateToACutoff() throws {
        for (level, cutoff) in [("off", Float(0)), ("exact", 0.40), ("near", 0.50), ("similar", 0.60)] {
            let json = #"{"duplicates":"\#(level)"}"#
            let prefs = try JSONDecoder().decode(AutoBuildPreferences.self, from: Data(json.utf8))
            XCTAssertEqual(prefs.similarPhotos, cutoff, level)
        }
    }

    func testOutOfRangeCutoffFallsBackToDefault() throws {
        let json = #"{"similarPhotos":1.5}"#
        let prefs = try JSONDecoder().decode(AutoBuildPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(prefs.similarPhotos, SimilarPhotos.default)
    }

    func testBookPageRangeSumsScenes() {
        // Two scenes of 5 with at most 4 per page need 2 pages each.
        XCTAssertEqual(AutoLayoutPlanner.feasiblePageRange(sceneSizes: [5, 5], allowedSizes: [1, 2, 3, 4]), 4...10)
        XCTAssertEqual(AutoLayoutPlanner.feasiblePageRange(sceneSizes: [], allowedSizes: [1, 2, 3, 4]), 0...0)
    }
}
