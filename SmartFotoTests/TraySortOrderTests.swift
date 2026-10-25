import XCTest
@testable import SmartFoto

final class TraySortOrderTests: XCTestCase {
    private func asset(_ name: String, day: Int?, score: Double?) -> Asset {
        Asset(originalFileName: name, relativePath: name, thumbnailRelativePath: name,
              pixelWidth: 100, pixelHeight: 100,
              captureDate: day.map { Date(timeIntervalSince1970: TimeInterval($0 * 86_400)) },
              qualityScore: score)
    }

    private lazy var assets = [asset("IMG_10.jpg", day: 3, score: 0.4),
                               asset("IMG_2.jpg", day: nil, score: nil),
                               asset("IMG_1.jpg", day: 1, score: 0.9),
                               asset("IMG_3.jpg", day: 2, score: 0.6)]

    private func names(_ order: TraySortOrder) -> [String] {
        order.sorted(assets).map(\.originalFileName)
    }

    func testImportOrderIsUnchanged() {
        XCTAssertEqual(names(.importOrder), ["IMG_10.jpg", "IMG_2.jpg", "IMG_1.jpg", "IMG_3.jpg"])
    }

    func testNameUsesNaturalNumbering() {
        XCTAssertEqual(names(.name), ["IMG_1.jpg", "IMG_2.jpg", "IMG_3.jpg", "IMG_10.jpg"])
    }

    func testDateIsChronologicalWithUndatedLast() {
        XCTAssertEqual(names(.date), ["IMG_1.jpg", "IMG_3.jpg", "IMG_10.jpg", "IMG_2.jpg"])
    }

    func testQualityIsDescendingWithUnscoredLast() {
        XCTAssertEqual(names(.quality), ["IMG_1.jpg", "IMG_3.jpg", "IMG_10.jpg", "IMG_2.jpg"])
    }
}
