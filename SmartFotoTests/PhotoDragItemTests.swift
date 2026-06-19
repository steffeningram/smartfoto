import XCTest
@testable import SmartFoto

/// Tests for the drag payload used by photo drag & drop (tray fill/arrange and
/// on-page move/swap). The String transport is the part most likely to break
/// silently, so we cover encode/decode round-trips and the legacy fallback.
final class PhotoDragItemTests: XCTestCase {

    func testTrayRoundTrip() {
        let ids = [UUID(), UUID()]
        let item = PhotoDragItem.tray(ids)
        let decoded = PhotoDragItem.decode([item.encoded])
        XCTAssertEqual(decoded?.assetIDs, ids)
        XCTAssertEqual(decoded?.source, .tray)
    }

    func testFrameRoundTrip() {
        let id = UUID()
        let item = PhotoDragItem.frame(assetID: id, spreadIndex: 3, side: .right, frameIndex: 2)
        let decoded = PhotoDragItem.decode([item.encoded])
        XCTAssertEqual(decoded?.assetIDs, [id])
        XCTAssertEqual(decoded?.source, .frame(spreadIndex: 3, side: .right, frameIndex: 2))
    }

    func testLegacyCommaSeparatedUUIDsDecodeAsTray() {
        let ids = [UUID(), UUID(), UUID()]
        let legacy = ids.map(\.uuidString).joined(separator: ",")
        let decoded = PhotoDragItem.decode([legacy])
        XCTAssertEqual(decoded?.assetIDs, ids)
        XCTAssertEqual(decoded?.source, .tray)
    }

    func testSingleBareUUIDDecodesAsTray() {
        let id = UUID()
        let decoded = PhotoDragItem.decode([id.uuidString])
        XCTAssertEqual(decoded?.assetIDs, [id])
        XCTAssertEqual(decoded?.source, .tray)
    }

    func testGarbageDecodesToNil() {
        XCTAssertNil(PhotoDragItem.decode(["not a uuid or json"]))
        XCTAssertNil(PhotoDragItem.decode([]))
    }

    func testDecodeUsesFirstUsableItem() {
        let id = UUID()
        let decoded = PhotoDragItem.decode(["garbage", id.uuidString])
        XCTAssertEqual(decoded?.assetIDs, [id])
    }
}
