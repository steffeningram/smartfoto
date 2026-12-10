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

    func test_forcedIncludesBypassDuplicateAndQualityChecks() async {
        var a = asset("a.jpg", version: PhotoAnalyzer.analysisVersion, score: 0.8)
        var b = asset("b.jpg", version: PhotoAnalyzer.analysisVersion, score: 0.6)
        a.featurePrint = [1, 0]
        b.featurePrint = [1, 0.1]  // a near-duplicate of a
        let poor = asset("poor.jpg", version: PhotoAnalyzer.analysisVersion, score: 0.05)
        let doc = document([a, b, poor])

        let first = await AutoBuildService().buildSuggestion(for: doc)
        XCTAssertEqual(Set(first.dropped.map(\.assetID)), [b.id, poor.id])
        XCTAssertEqual(first.dropped.first { $0.assetID == b.id }?.duplicateOf, a.id)

        let second = await AutoBuildService().buildSuggestion(for: doc, forcedIncludes: [b.id, poor.id])
        XCTAssertTrue(second.dropped.isEmpty)
        XCTAssertEqual(Set(second.selected), [a.id, b.id, poor.id])
    }

    func test_onlyRepeatsFromTheSameMomentAreLeftOut() async {
        // Prints 0.45 apart: a repeat when shot next to each other, a different
        // photo when taken an hour later (with other shots in between).
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func shot(_ name: String, _ print: [Float], at seconds: TimeInterval, score: Double) -> Asset {
            var a = asset(name, version: PhotoAnalyzer.analysisVersion, score: score)
            a.featurePrint = print
            a.captureDate = start.addingTimeInterval(seconds)
            return a
        }
        let first = shot("burst1.jpg", [1, 0, 0], at: 0, score: 0.8)
        let second = shot("burst2.jpg", [1, 0.45, 0], at: 5, score: 0.6)
        let later = shot("later.jpg", [1, -0.45, 0], at: 3600, score: 0.6)

        let suggestion = await AutoBuildService().buildSuggestion(for: document([first, second, later]))
        XCTAssertEqual(suggestion.dropped.map(\.assetID), [second.id])
        XCTAssertEqual(suggestion.dropped.first?.duplicateOf, first.id)
        XCTAssertTrue(suggestion.selected.contains(later.id))
    }
}
