import XCTest
@testable import SmartFoto

@MainActor
final class AutoBuildServiceTests: XCTestCase {

    /// A document whose assets each have a small noise thumbnail.
    private func document(_ assets: [Asset]) -> SmartFotoDocument {
        var doc = SmartFotoDocument()
        doc.project = BookProject.new(spec: BookSpec(blurbSizeID: "standard-portrait-8x10",
                                                     coverType: .softcover, paperType: .standard))
        doc.project.assets = assets
        for asset in assets {
            doc.pendingThumbnailData[asset.thumbnailRelativePath] = MemoryTestSupport.noiseJPEG(width: 160, height: 120)
        }
        return doc
    }

    private func asset(_ name: String, version: Int?, score: Double? = 0.7) -> Asset {
        var a = Asset(originalFileName: name, relativePath: "\(UUID())_\(name)",
                      thumbnailRelativePath: "\(UUID())_thumb.jpg",
                      pixelWidth: 4000, pixelHeight: 3000, qualityScore: score)
        a.analysisVersion = version
        return a
    }

    func test_outdatedAnalysisIsRefreshedOnce() async {
        let legacy = asset("old.jpg", version: nil)
        let current = asset("new.jpg", version: PhotoAnalyzer.analysisVersion)
        let suggestion = await AutoBuildService().buildSuggestion(for: document([legacy, current]))

        XCTAssertEqual(suggestion.refreshedAssets.map(\.id), [legacy.id],
                       "only the outdated asset is re-analysed")
        let refreshed = suggestion.refreshedAssets[0]
        XCTAssertEqual(refreshed.analysisVersion, PhotoAnalyzer.analysisVersion)
        XCTAssertNotNil(refreshed.qualityScore)
        XCTAssertFalse(refreshed.needsAnalysis)
    }

    func test_everyPhotoIsPlacedOrListedAsDropped() async {
        let assets = (0..<9).map { asset("p\($0).jpg", version: PhotoAnalyzer.analysisVersion,
                                         score: $0 == 0 ? 0.05 : 0.7) }
        let suggestion = await AutoBuildService().buildSuggestion(for: document(assets))
        let accounted = Set(suggestion.selected).union(suggestion.dropped.map(\.assetID))
        XCTAssertEqual(accounted, Set(assets.map(\.id)))
        XCTAssertTrue(suggestion.dropped.contains { $0.assetID == assets[0].id },
                      "the low-quality photo is listed, not silently lost")
    }
}
