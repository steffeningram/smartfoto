import XCTest
import CoreGraphics
@testable import SmartFoto

final class AssetCodableTests: XCTestCase {
    func testFocalPointRoundTrips() throws {
        let a = Asset(originalFileName: "x.jpg", relativePath: "x", thumbnailRelativePath: "xt",
                      pixelWidth: 100, pixelHeight: 200, focalPoint: CGPoint(x: 0.3, y: 0.7))
        let data = try JSONEncoder().encode(a)
        let back = try JSONDecoder().decode(Asset.self, from: data)
        XCTAssertEqual(back.focalPoint?.x ?? -1, 0.3, accuracy: 1e-9)
        XCTAssertEqual(back.focalPoint?.y ?? -1, 0.7, accuracy: 1e-9)
    }

    func testDecodingLegacyJSONWithoutFocalPointYieldsNil() throws {
        let legacy = """
        {"id":"\(UUID().uuidString)","originalFileName":"x.jpg","relativePath":"x",
         "thumbnailRelativePath":"xt","pixelWidth":100,"pixelHeight":200}
        """.data(using: .utf8)!
        let back = try JSONDecoder().decode(Asset.self, from: legacy)
        XCTAssertNil(back.focalPoint)
    }

    func testDecodingLegacyJSONWithoutContentHashYieldsNil() throws {
        let legacy = """
        {"id":"\(UUID().uuidString)","originalFileName":"a.jpg","relativePath":"a",
         "thumbnailRelativePath":"at","pixelWidth":10,"pixelHeight":10}
        """.data(using: .utf8)!
        let asset = try JSONDecoder().decode(Asset.self, from: legacy)
        XCTAssertNil(asset.contentHash)
    }
}
