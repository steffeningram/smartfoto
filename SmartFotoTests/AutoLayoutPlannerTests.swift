import XCTest
@testable import SmartFoto

final class AutoLayoutPlannerTests: XCTestCase {

    func testPackEvenlyDistributesPages() {
        let pages = AutoLayoutPlanner.packPages(photoCount: 7, maxPerPage: 4)
        XCTAssertEqual(pages, [4, 3])
    }

    func testPackSinglePageWhenUnderMax() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 3, maxPerPage: 4), [3])
    }

    func testPackThreePagesBalanced() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 10, maxPerPage: 4), [4, 3, 3])
    }

    func testPackZeroPhotosIsEmpty() {
        XCTAssertEqual(AutoLayoutPlanner.packPages(photoCount: 0, maxPerPage: 4), [])
    }
}
