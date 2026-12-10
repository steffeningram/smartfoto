import Foundation

/// Pure near-duplicate grouping. Given pairwise distances (smaller = more
/// similar), it forms *star* groups: photos are taken best-scored first, and
/// each photo not yet in a group is kept and gathers the ungrouped photos within
/// `threshold` of itself. So every photo left out looks like the specific photo
/// kept in its place, which is what the review promises ("Similar to …").
///
/// Why not the alternatives, measured on a real 593-photo wedding set:
/// - Single linkage chains: a slow sequence merged 208 photos into one group.
/// - Complete linkage (every pair alike) keeps nearly every frame of a burst
///   whose first and last frames drift apart, so the book stays too full.
///
/// Photos are only compared with their neighbours in shooting order (see
/// `ShootingOrder`): pre-sorted sets put the takes of one moment next to each
/// other, while two different group photos an hour apart can look alike to the
/// feature print. Exact repeats (below `anywhereThreshold`) are caught anywhere.
///
/// Independent of Vision so it can be unit-tested with a synthetic distance
/// closure; `AutoBuildService` supplies a closure over the persisted prints.
enum DuplicateGrouper {

    struct Dropped: Equatable {
        let index: Int
        /// The kept item this one was a duplicate of.
        let keptRepresentative: Int
    }

    struct Result: Equatable {
        var kept: [Int]
        var dropped: [Dropped]
    }

    /// Two items closer than some threshold, with their distance.
    struct Pair: Equatable {
        let a: Int
        let b: Int
        let distance: Float
    }

    /// Below this distance two photos are repeats wherever they are in the set.
    static let anywhereThreshold: Float = 0.25

    /// Which photos are close enough in the shooting order to be compared:
    /// sorted by capture date (file name for ties and undated photos), at most
    /// `window` positions and `maxGap` apart.
    struct ShootingOrder {
        static let window = 8
        static let maxGap: TimeInterval = 15 * 60

        private let position: [Int]
        private let dates: [Date?]

        init(dates: [Date?], names: [String]) {
            precondition(dates.count == names.count)
            let order = dates.indices.sorted { i, j in
                if let a = dates[i], let b = dates[j], a != b { return a < b }
                if (dates[i] == nil) != (dates[j] == nil) { return dates[i] != nil }
                return names[i].localizedStandardCompare(names[j]) == .orderedAscending
            }
            var position = [Int](repeating: 0, count: dates.count)
            for (k, i) in order.enumerated() { position[i] = k }
            self.position = position
            self.dates = dates
        }

        func areNeighbours(_ i: Int, _ j: Int) -> Bool {
            guard abs(position[i] - position[j]) <= Self.window else { return false }
            if let a = dates[i], let b = dates[j], abs(a.timeIntervalSince(b)) > Self.maxGap { return false }
            return true
        }
    }

    /// All pairs closer than `maxThreshold` that may be compared (neighbours in
    /// `order`, or exact repeats), closest first. Computing these once lets a UI
    /// re-group at any threshold up to `maxThreshold` without re-measuring.
    /// Without an `order`, every pair may be compared.
    static func candidatePairs(count: Int,
                               distance: (Int, Int) -> Float,
                               order: ShootingOrder? = nil,
                               below maxThreshold: Float) -> [Pair] {
        guard count > 1 else { return [] }
        var pairs: [Pair] = []
        for i in 0..<(count - 1) {
            for j in (i + 1)..<count {
                let close = order?.areNeighbours(i, j) ?? true
                let limit = close ? maxThreshold : min(maxThreshold, anywhereThreshold)
                let d = distance(i, j)
                if d < limit { pairs.append(Pair(a: i, b: j, distance: d)) }
            }
        }
        return pairs.sorted { $0.distance < $1.distance }
    }

    static func dedupe(
        count: Int,
        score: (Int) -> Double,
        tiebreak: (Int) -> Double = { _ in 0 },
        distance: (Int, Int) -> Float,
        order: ShootingOrder? = nil,
        threshold: Float
    ) -> Result {
        dedupe(count: count, score: score, tiebreak: tiebreak,
               pairs: candidatePairs(count: count, distance: distance, order: order, below: threshold),
               threshold: threshold)
    }

    /// Star-groups using precomputed `pairs` (any order; only those under
    /// `threshold` count). `tiebreak` orders photos with equal scores, e.g.
    /// face capture quality within a burst.
    static func dedupe(
        count: Int,
        score: (Int) -> Double,
        tiebreak: (Int) -> Double = { _ in 0 },
        pairs: [Pair],
        threshold: Float
    ) -> Result {
        guard count > 0 else { return Result(kept: [], dropped: []) }

        var neighbours = [[Int]](repeating: [], count: count)
        for p in pairs where p.distance < threshold {
            neighbours[p.a].append(p.b)
            neighbours[p.b].append(p.a)
        }

        let best = (0..<count).sorted { x, y in
            let sx = score(x), sy = score(y)
            if sx != sy { return sx > sy }
            let tx = tiebreak(x), ty = tiebreak(y)
            if tx != ty { return tx > ty }
            return x < y
        }
        var grouped = [Bool](repeating: false, count: count)
        var kept: [Int] = []
        var dropped: [Dropped] = []
        for leader in best where !grouped[leader] {
            grouped[leader] = true
            kept.append(leader)
            for m in neighbours[leader] where !grouped[m] {
                grouped[m] = true
                dropped.append(Dropped(index: m, keptRepresentative: leader))
            }
        }
        kept.sort()
        dropped.sort { $0.index < $1.index }
        return Result(kept: kept, dropped: dropped)
    }

    /// Convenience for live UI previews: the number of photos that would remain
    /// after de-duplication at `threshold`. Same result as `dedupe(...).kept.count`.
    static func keptCount(count: Int,
                          score: (Int) -> Double,
                          distance: (Int, Int) -> Float,
                          threshold: Float) -> Int {
        dedupe(count: count, score: score, distance: distance, threshold: threshold).kept.count
    }
}

/// How alike two photos must be for Auto Build to leave one out: a feature-print
/// distance between a kept photo and the photos it stands in for. Calibrated by
/// eye on real photo sets (consecutive frames of pre-sorted wedding and party
/// sets): below ~0.40 is the very same moment, up to ~0.50 a repeat with a new
/// expression or small re-framing, and from ~0.55 a different shot of the same
/// scene (other angle, other guests in the same spot).
enum SimilarPhotos {
    /// The slider's range; 0 (outside it) keeps every photo.
    static let range: ClosedRange<Float> = 0.30...0.65
    static let `default`: Float = 0.50

    /// What a cutoff leaves out, in words.
    static func explanation(_ threshold: Float) -> String {
        switch threshold {
        case ..<0.01: return "Keeps every photo."
        case ..<0.42: return "Leaves out repeats of the very same moment."
        case ..<0.55: return "Leaves out repeats of a moment: a new expression or a small re-framing."
        default:      return "Also leaves out different shots of the same scene."
        }
    }

    /// The cutoff for a level saved by an older build ("off", "exact", "near",
    /// "similar"), or nil for anything else.
    static func legacyThreshold(_ level: String) -> Float? {
        switch level {
        case "off":     return 0
        case "exact":   return 0.40
        case "near":    return `default`
        case "similar": return 0.60
        default:        return nil
        }
    }
}
