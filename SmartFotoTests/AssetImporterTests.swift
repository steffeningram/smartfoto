import XCTest
import ImageIO
import CoreGraphics
@testable import SmartFoto

final class AssetImporterTests: XCTestCase {

    /// Writes a solid-gray JPEG of the given STORAGE dimensions to a temp file,
    /// optionally tagging an EXIF orientation (1 = upright … 6 = rotate-90-CW).
    func writeJPEG(width: Int, height: Int, orientation: UInt32? = nil,
                   name: String = UUID().uuidString + ".jpg") -> URL {
        let ctx = CGContext(data: nil, width: width, height: height,
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = ctx.makeImage()!
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(name)
        let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        var props: [CFString: Any] = [:]
        if let orientation { props[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        CGImageDestinationFinalize(dest)
        return url
    }

    func test_import_keepsDimensionsForUprightOrientation() {
        let url = writeJPEG(width: 400, height: 300, orientation: 1)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.assets[0].pixelWidth, 400)
        XCTAssertEqual(result.assets[0].pixelHeight, 300)
    }

    func test_import_keepsDimensionsWhenNoOrientationTag() {
        let url = writeJPEG(width: 400, height: 300, orientation: nil)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.assets[0].pixelWidth, 400)
        XCTAssertEqual(result.assets[0].pixelHeight, 300)
    }

    func test_import_swapsDimensionsForRotatedEXIFOrientation() {
        // Orientation 6: stored landscape, displays as portrait.
        let url = writeJPEG(width: 400, height: 300, orientation: 6)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.assets[0].pixelWidth, 300)
        XCTAssertEqual(result.assets[0].pixelHeight, 400)
    }

    func test_import_reportsUnreadableFileAsSkipped() {
        let missing = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("does-not-exist-\(UUID().uuidString).jpg")
        let result = AssetImporter.importAssets(from: [missing])
        XCTAssertTrue(result.assets.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].fileName, missing.lastPathComponent)
        XCTAssertEqual(result.skipped[0].reason, "Couldn't read the file")
    }

    func test_import_reportsNonImageFileAsSkipped() {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("not-an-image-\(UUID().uuidString).jpg")
        try! Data("plain text".utf8).write(to: url)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertTrue(result.assets.isEmpty)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].reason, "Not a readable image")
    }

    func test_import_goodAndBadMix_importsGoodAndReportsBad() {
        let good = writeJPEG(width: 100, height: 100)
        let bad = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("missing-\(UUID().uuidString).jpg")
        let result = AssetImporter.importAssets(from: [good, bad])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.skipped.count, 1)
    }

    func test_import_setsContentHash() {
        let url = writeJPEG(width: 100, height: 100)
        let result = AssetImporter.importAssets(from: [url])
        XCTAssertEqual(result.assets[0].contentHash?.count, 64) // SHA-256 hex
    }

    func test_import_skipsDuplicateWithinSameBatch() {
        let url = writeJPEG(width: 100, height: 100)
        let result = AssetImporter.importAssets(from: [url, url])
        XCTAssertEqual(result.assets.count, 1)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(result.skipped[0].reason, "Already imported")
    }

    func test_import_skipsDuplicateOfExistingAsset() {
        let url = writeJPEG(width: 100, height: 100)
        let first = AssetImporter.importAssets(from: [url])
        let second = AssetImporter.importAssets(
            from: [url],
            existingHashes: Set(first.assets.compactMap(\.contentHash)))
        XCTAssertTrue(second.assets.isEmpty)
        XCTAssertEqual(second.skipped.first?.reason, "Already imported")
    }

    func test_import_dataSurvivesSourceOverwrite() throws {
        // Imported bytes must belong to the document: editing or replacing the
        // user's original afterwards can't change (or truncate) them.
        let url = writeJPEG(width: 120, height: 80)
        let original = try Data(contentsOf: url)
        let result = AssetImporter.importAssets(from: [url])
        let asset = try XCTUnwrap(result.assets.first)

        // A non-atomic write rewrites the same file in place (same inode).
        try Data(repeating: 0xAB, count: 10).write(to: url)

        XCTAssertEqual(result.assetData[asset.relativePath], original)
    }

    func test_import_leavesNoStagingFiles() {
        let url = writeJPEG(width: 100, height: 100)
        _ = AssetImporter.importAssets(from: [url])
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("SmartFotoStaging", isDirectory: true)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "staging clones must be removed: \(leftovers)")
    }
}
