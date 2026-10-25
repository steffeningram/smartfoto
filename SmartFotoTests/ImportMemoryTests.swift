import XCTest
@testable import SmartFoto

/// Importing photos must not copy their full bytes onto the heap.
final class ImportMemoryTests: XCTestCase {

    func test_importHeapGrowth_isSmall() {
        // 8 × 24 MP noise JPEGs ≈ 136 MB on disk. Reading them with
        // Data(contentsOf:) put all of it on the heap (165 MB measured) and kept
        // it until the window closed; memory-mapped data isn't on the heap.
        let photos = MemoryTestSupport.writeNoiseJPEGs(count: 8)
        defer { try? FileManager.default.removeItem(at: photos[0].deletingLastPathComponent()) }

        let before = MemoryTestSupport.liveHeapMB()
        let result = AssetImporter.importAssets(from: photos, analyze: true)
        let growth = MemoryTestSupport.liveHeapMB() - before

        XCTAssertEqual(result.assets.count, 8)
        XCTAssertLessThan(growth, 40, "import held \(Int(growth)) MB")
        withExtendedLifetime(result) {}   // measured while the result is still held
    }
}
