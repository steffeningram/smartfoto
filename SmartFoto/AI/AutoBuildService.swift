import Foundation
import CoreGraphics
import ImageIO
import Vision

/// The result of an auto-build run, presented to the user for review before it
/// is applied to the document.
struct AutoBuildSuggestion {
    /// The full spread list (cover at index 0) the planner produced.
    let plannedSpreads: [Spread]
    /// Asset IDs kept and placed, in placement order.
    let selected: [UUID]
    /// Photos excluded, with a human-readable reason.
    let dropped: [DroppedPhoto]
    /// Assets whose analysis was missing or outdated and was re-run during this
    /// build. Applying the suggestion writes them back so it happens only once.
    var refreshedAssets: [Asset] = []
}

/// A photo Auto Build left out, and why.
struct DroppedPhoto: Equatable {
    let assetID: UUID
    let reason: String
    /// For a duplicate: the kept photo it repeats.
    var duplicateOf: UUID? = nil
}

/// Orchestrates the on-device auto-build pipeline: load thumbnails → analyze
/// (Vision, off-main) → de-duplicate → score → cluster chronologically → plan
/// spreads. Marshals only the final value-type result back to the main actor.
@MainActor
final class AutoBuildService {

    /// Runs the full pipeline for `document` and returns a reviewable suggestion.
    /// Heavy work runs off the main thread; `BookProject`/`Asset`/`Data` are all
    /// value types, so the snapshot is safe to hand to the background task.
    /// `forcedIncludes` are photos the user chose to keep from a previous
    /// review: they bypass duplicate skipping and the quality gate.
    func buildSuggestion(
        for document: SmartFotoDocument,
        options: AutoLayoutOptions = .default,
        forcedIncludes: Set<UUID> = []
    ) async -> AutoBuildSuggestion {
        let assets = document.project.assets
        let thumbs = document.pendingThumbnailData
        let coverSpread = document.project.spreads.first { $0.isCover } ?? .makeCover()
        let trim = document.project.spec.trimSize
        let pageAspect = trim.height > 0 ? Double(trim.width / trim.height) : 1.0
        var planOptions = options
        planOptions.pageSpacing = document.project.spacing
        let finalOptions = planOptions

        return await Task.detached(priority: .userInitiated) {
            Self.runPipeline(assets: assets, thumbnails: thumbs,
                             coverSpread: coverSpread, options: finalOptions,
                             forcedIncludes: forcedIncludes,
                             pageAspect: pageAspect, analyzer: PhotoAnalyzer())
        }.value
    }

    /// Pure-ish pipeline body (no main-actor state). `nonisolated static` so it
    /// can run on the detached task.
    nonisolated private static func runPipeline(
        assets: [Asset],
        thumbnails: [String: Data],
        coverSpread: Spread,
        options: AutoLayoutOptions,
        forcedIncludes: Set<UUID>,
        pageAspect: Double,
        analyzer: PhotoAnalyzer
    ) -> AutoBuildSuggestion {
        struct Analyzed {
            let asset: Asset
            let score: Double
            let featurePrint: [Float]?
        }
        var analyzed: [Analyzed] = []
        var refreshed: [Asset] = []
        // INVARIANT: consume analysis persisted at import. Only assets whose
        // analysis is missing or older than `PhotoAnalyzer.analysisVersion` are
        // analysed here (from the thumbnail), and the result is returned for
        // the caller to persist — so each photo is re-analysed at most once,
        // never on every build.
        for asset in assets {
            // If neither persisted analysis nor a thumbnail is available, still
            // include the asset with a neutral score so it is NEVER silently
            // dropped — every imported photo ends up either placed or
            // explicitly listed as skipped.
            if asset.needsAnalysis,
               let data = thumbnails[asset.thumbnailRelativePath],
               let cg = Self.cgImage(from: data) {
                let out = analyzer.analyze(cgImage: cg,
                                           pixelWidth: asset.pixelWidth,
                                           pixelHeight: asset.pixelHeight)
                var updated = asset
                updated.qualityScore = PhotoScoring.composite(out.metrics)
                updated.featurePrint = PhotoAnalyzer.featureVector(out.featurePrint)
                updated.focalPoint = out.focalPoint
                updated.aestheticScore = out.metrics.aesthetic
                updated.faceQuality = out.metrics.faceQuality
                updated.analysisVersion = PhotoAnalyzer.analysisVersion
                refreshed.append(updated)
                analyzed.append(Analyzed(asset: updated, score: updated.qualityScore!,
                                         featurePrint: updated.featurePrint))
            } else {
                analyzed.append(Analyzed(asset: asset, score: asset.qualityScore ?? 0.5,
                                         featurePrint: asset.featurePrint))
            }
        }

        var dropped: [DroppedPhoto] = []

        // De-duplicate (keep best per burst).
        let dedupe = DuplicateGrouper.dedupe(
            count: analyzed.count,
            score: { analyzed[$0].score },
            tiebreak: { analyzed[$0].asset.faceQuality ?? 0 },
            distance: { PhotoAnalyzer.vectorDistance(analyzed[$0].featurePrint, analyzed[$1].featurePrint) },
            order: DuplicateGrouper.ShootingOrder(dates: analyzed.map(\.asset.captureDate),
                                                  names: analyzed.map(\.asset.originalFileName)),
            threshold: options.duplicateDistanceThreshold
        )
        var survivors = dedupe.kept
        for d in dedupe.dropped {
            if forcedIncludes.contains(analyzed[d.index].asset.id) {
                survivors.append(d.index)
                continue
            }
            let kept = analyzed[d.keptRepresentative].asset
            dropped.append(DroppedPhoto(assetID: analyzed[d.index].asset.id,
                                        reason: "Similar to \(kept.originalFileName), which scored higher",
                                        duplicateOf: kept.id))
        }

        // Quality gate on the kept set.
        var keepers: [Analyzed] = []
        for idx in survivors.sorted() {
            let a = analyzed[idx]
            if a.score < options.minQualityScore, !forcedIncludes.contains(a.asset.id) {
                dropped.append(DroppedPhoto(assetID: a.asset.id,
                                            reason: String(format: "Low quality (%.0f%%)", a.score * 100)))
            } else {
                keepers.append(a)
            }
        }

        // To ScoredAsset → scenes (ordered per sortOrder) → planned spreads.
        let scored = keepers.map {
            ScoredAsset(assetID: $0.asset.id, captureDate: $0.asset.captureDate, score: $0.score,
                        imageAspect: $0.asset.pixelHeight > 0
                            ? Double($0.asset.pixelWidth) / Double($0.asset.pixelHeight) : 1.0,
                        focalPoint: $0.asset.focalPoint,
                        name: $0.asset.originalFileName)
        }
        let scenes = Self.makeScenes(scored, options: options)
        let spreads = AutoLayoutPlanner.plan(scenes: scenes, coverSpread: coverSpread,
                                             options: options, pageAspect: pageAspect)

        var selected: [UUID] = []
        for spread in spreads where !spread.isCover {
            for page in [spread.leftPage, spread.rightPage] {
                for frame in page.frames { if let id = frame.assetID { selected.append(id) } }
            }
        }

        return AutoBuildSuggestion(plannedSpreads: spreads, selected: selected, dropped: dropped,
                                   refreshedAssets: refreshed)
    }

    /// Builds the scene list per the chosen sort order. `.date` groups photos into
    /// chronological scenes; `.name`/`.quality` produce one flat, sorted scene.
    nonisolated static func makeScenes(_ scored: [ScoredAsset],
                                       options: AutoLayoutOptions) -> [[ScoredAsset]] {
        switch options.sortOrder {
        case .date:
            return ChronologicalGrouper.cluster(scored, gapSeconds: options.sceneGapSeconds)
        case .name:
            let sorted = scored.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return sorted.isEmpty ? [] : [sorted]
        case .quality:
            let sorted = scored.sorted { $0.score > $1.score }
            return sorted.isEmpty ? [] : [sorted]
        }
    }

    nonisolated private static func cgImage(from data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }
}
