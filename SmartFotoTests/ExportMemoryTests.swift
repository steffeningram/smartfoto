import XCTest
@testable import SmartFoto

/// Export memory must not grow with the decoded size of every photo in the book.
final class ExportMemoryTests: XCTestCase {

    func test_imageCache_evictDropsEntry() {
        let cache = ImageCache()
        let jpeg = MemoryTestSupport.noiseJPEG(width: 64, height: 48)
        XCTAssertNotNil(cache.orientedImage(forKey: "a", data: jpeg, maxPixelSize: 64))

        // Still cached: corrupt data for the same key is never decoded.
        XCTAssertNotNil(cache.orientedImage(forKey: "a", data: Data([0, 1, 2]), maxPixelSize: 64))

        cache.evict("a")
        XCTAssertNil(cache.orientedImage(forKey: "a", data: Data([0, 1, 2]), maxPixelSize: 64),
                     "an evicted entry must be decoded again, not served from the cache")
    }

    /// Peak footprint growth while exporting, sampled after every page.
    private func exportPeakGrowthMB(_ document: SmartFotoDocument) throws -> Double {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExportMemoryTests-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let start = MemoryTestSupport.currentFootprintMB()
        var peak = start
        try PDFExporter.export(document: document, to: url) { _, _ in
            peak = max(peak, MemoryTestSupport.currentFootprintMB())
        }
        return peak - start
    }

    func test_exportPeakGrowthPerPhoto_isBounded() throws {
        // 24 MP noise photos, one per page. Keeping every decoded photo until the
        // end grew the footprint ~130 MB per photo; freeing each after its last
        // page leaves only CoreGraphics' own purgeable cache (~20–36 MB/photo).
        let photos = MemoryTestSupport.writeNoiseJPEGs(count: 8)
        defer { try? FileManager.default.removeItem(at: photos[0].deletingLastPathComponent()) }

        let growth4 = try exportPeakGrowthMB(MemoryTestSupport.documentWithPhotos(Array(photos.prefix(4))))
        let growth8 = try exportPeakGrowthMB(MemoryTestSupport.documentWithPhotos(photos))
        let perPhoto = (growth8 - growth4) / 4
        XCTAssertLessThan(perPhoto, 70, "export grew \(Int(perPhoto)) MB per extra photo")
    }
}
