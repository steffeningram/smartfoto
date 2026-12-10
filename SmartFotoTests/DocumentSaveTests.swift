import XCTest
@testable import SmartFoto

/// Saving reuses the previous package's file wrappers, so photos that did not
/// change are hard-linked from the old package instead of being copied again.
final class DocumentSaveTests: XCTestCase {

    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocumentSaveTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: - Helpers

    private func addPhoto(_ name: String, to doc: inout SmartFotoDocument) {
        doc.pendingAssetData["\(name).jpg"] = MemoryTestSupport.noiseJPEG(width: 400, height: 300)
        doc.pendingThumbnailData["\(name)_thumb.jpg"] = MemoryTestSupport.noiseJPEG(width: 40, height: 30)
    }

    /// Writes `wrapper` the way the document system does on a safe save: into a
    /// new location, with the current file as `originalContentsURL`.
    private func save(_ wrapper: FileWrapper, to url: URL, original: URL?) throws {
        try wrapper.write(to: url, options: [], originalContentsURL: original)
    }

    private func inode(_ url: URL) throws -> UInt64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.systemFileNumber] as! NSNumber).uint64Value
    }

    private func names(in url: URL) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: url.path))
    }

    // MARK: - Tests

    func testRoundTripThroughPackageWrapper() throws {
        var doc = SmartFotoDocument()
        doc.project.title = "Round Trip"
        addPhoto("a", to: &doc)

        let url = dir.appendingPathComponent("A.smartfoto")
        try save(try doc.packageWrapper(updating: nil), to: url, original: nil)

        let reopened = try SmartFotoDocument(packageWrapper: FileWrapper(url: url))
        XCTAssertEqual(reopened.project.title, "Round Trip")
        XCTAssertEqual(reopened.pendingAssetData["a.jpg"], doc.pendingAssetData["a.jpg"])
        XCTAssertEqual(reopened.pendingThumbnailData["a_thumb.jpg"], doc.pendingThumbnailData["a_thumb.jpg"])
    }

    func testResaveHardLinksUnchangedPhotosAndWritesNewOnes() throws {
        var doc = SmartFotoDocument()
        addPhoto("a", to: &doc)
        addPhoto("b", to: &doc)
        let first = dir.appendingPathComponent("first.smartfoto")
        try save(try doc.packageWrapper(updating: nil), to: first, original: nil)

        // Reopen, as the app does, then edit and import one more photo.
        let existing = try FileWrapper(url: first)
        var reopened = try SmartFotoDocument(packageWrapper: existing)
        reopened.project.title = "Edited"
        addPhoto("c", to: &reopened)

        let second = dir.appendingPathComponent("second.smartfoto")
        try save(try reopened.packageWrapper(updating: existing), to: second, original: first)

        // Unchanged photos are the same files on disk (hard links), not copies.
        for path in ["Assets/a.jpg", "Assets/b.jpg", "Thumbnails/a_thumb.jpg"] {
            XCTAssertEqual(try inode(second.appendingPathComponent(path)),
                           try inode(first.appendingPathComponent(path)), path)
        }
        XCTAssertEqual(try names(in: second.appendingPathComponent("Assets")),
                       ["a.jpg", "b.jpg", "c.jpg"])

        let again = try SmartFotoDocument(packageWrapper: FileWrapper(url: second))
        XCTAssertEqual(again.project.title, "Edited")
        XCTAssertEqual(again.pendingAssetData["c.jpg"], reopened.pendingAssetData["c.jpg"])
        XCTAssertEqual(try names(in: second), ["book.json", "Assets", "Thumbnails"])
    }

    func testResaveDropsPhotosNoLongerInTheDocument() throws {
        var doc = SmartFotoDocument()
        addPhoto("a", to: &doc)
        let first = dir.appendingPathComponent("first.smartfoto")
        try save(try doc.packageWrapper(updating: nil), to: first, original: nil)

        let existing = try FileWrapper(url: first)
        var reopened = try SmartFotoDocument(packageWrapper: existing)
        reopened.pendingAssetData.removeAll()      // as NewBookSheet's reset does
        reopened.pendingThumbnailData.removeAll()

        let second = dir.appendingPathComponent("second.smartfoto")
        try save(try reopened.packageWrapper(updating: existing), to: second, original: first)

        XCTAssertEqual(try names(in: second.appendingPathComponent("Assets")), [])
        XCTAssertEqual(try names(in: second.appendingPathComponent("Thumbnails")), [])
    }
}
