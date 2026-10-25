import XCTest
import AppKit
@testable import SmartFoto

final class AssetImageProviderTests: XCTestCase {

    func test_fallbackWithoutThumbnail_isDownsampled() throws {
        // With no thumbnail, the canvas used to decode and cache the full photo
        // (~96 MB each at 24 MP, up to 200 of them). It must get a thumbnail-
        // sized image instead.
        let asset = Asset(originalFileName: "big.jpg", relativePath: "big-\(UUID()).jpg",
                          thumbnailRelativePath: "missing_thumb.jpg",
                          pixelWidth: 2000, pixelHeight: 1500)
        var doc = SmartFotoDocument()
        doc.pendingAssetData[asset.relativePath] = MemoryTestSupport.noiseJPEG(width: 2000, height: 1500)

        let image = try XCTUnwrap(AssetImageProvider.shared.image(for: asset, in: doc))
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertLessThanOrEqual(max(cg.width, cg.height), AssetImporter.thumbnailMaxDimension * 2)
    }

    func test_thumbnailIsPreferredWhenPresent() throws {
        let asset = Asset(originalFileName: "p.jpg", relativePath: "p-\(UUID()).jpg",
                          thumbnailRelativePath: "p-\(UUID())_thumb.jpg",
                          pixelWidth: 2000, pixelHeight: 1500)
        var doc = SmartFotoDocument()
        doc.pendingAssetData[asset.relativePath] = MemoryTestSupport.noiseJPEG(width: 2000, height: 1500)
        doc.pendingThumbnailData[asset.thumbnailRelativePath] = MemoryTestSupport.noiseJPEG(width: 120, height: 90)

        let image = try XCTUnwrap(AssetImageProvider.shared.image(for: asset, in: doc))
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(cg.width, 120)
    }
}
