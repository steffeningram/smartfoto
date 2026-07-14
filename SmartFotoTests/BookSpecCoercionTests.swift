import XCTest
@testable import SmartFoto

final class BookSpecCoercionTests: XCTestCase {

    private func spec(size: String, cover: CoverType, paper: PaperType) -> BookSpec {
        var s = BookSpec()
        s.blurbSizeID = size
        s.coverType = cover
        s.paperType = paper
        return s
    }

    func test_unsupportedCover_coercesToFirstSupported() {
        var s = spec(size: "small-square-7x7", cover: .hardcoverDustJacket, paper: .standard)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .softcover)
        XCTAssertEqual(s.paperType, .standard)   // untouched, still supported
    }

    func test_unsupportedPaperAndCover_bothCoerce() {
        var s = spec(size: "large-format-portrait-8x10", cover: .softcover, paper: .standard)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .hardcoverImageWrap)
        XCTAssertEqual(s.paperType, .proLine)
    }

    func test_supportedOptions_areLeftAlone() {
        var s = spec(size: "standard-portrait-8x10", cover: .hardcoverDustJacket, paper: .premiumLustre)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .hardcoverDustJacket)
        XCTAssertEqual(s.paperType, .premiumLustre)
    }

    func test_unknownSizeID_leavesSpecUnchanged() {
        var s = spec(size: "no-such-size", cover: .hardcoverDustJacket, paper: .proLine)
        s.coerceToSupportedOptions()
        XCTAssertEqual(s.coverType, .hardcoverDustJacket)
        XCTAssertEqual(s.paperType, .proLine)
    }
}
