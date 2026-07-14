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
}
