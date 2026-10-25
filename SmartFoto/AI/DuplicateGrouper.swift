import Foundation

/// Pure near-duplicate grouping. Given pairwise distances (smaller = more
/// similar), it groups items with complete linkage: an item joins a group only
/// if it is within `threshold` of EVERY member, and the closest pairs are
/// grouped first. (Single linkage chains: on a real 593-photo wedding set it
/// merged 208 photos of a slow sequence into one "duplicate".) The
/// highest-scored member of each group is kept. Independent of Vision so it can
/// be unit-tested with a synthetic distance closure; `AutoBuildService` supplies
/// a closure over the persisted feature prints.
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

    /// All pairs closer than `maxThreshold`, closest first. Computing these once
    /// lets a UI re-group at any threshold up to `maxThreshold` without
    /// re-measuring every pair.
    static func candidatePairs(count: Int,
                               distance: (Int, Int) -> Float,
                               below maxThreshold: Float) -> [Pair] {
        guard count > 1 else { return [] }
        var pairs: [Pair] = []
        for i in 0..<(count - 1) {
            for j in (i + 1)..<count {
                let d = distance(i, j)
                if d < maxThreshold { pairs.append(Pair(a: i, b: j, distance: d)) }
            }
        }
        return pairs.sorted { $0.distance < $1.distance }
    }

    static func dedupe(
        count: Int,
        score: (Int) -> Double,
        tiebreak: (Int) -> Double = { _ in 0 },
        distance: (Int, Int) -> Float,
        threshold: Float
    ) -> Result {
        dedupe(count: count, score: score, tiebreak: tiebreak,
               pairs: candidatePairs(count: count, distance: distance, below: threshold),
               threshold: threshold)
    }

    /// Groups using precomputed `pairs` (any order; only those under
    /// `threshold` count). `tiebreak` orders members with equal scores, e.g.
    /// face capture quality within a burst.
    static func dedupe(
        count: Int,
        score: (Int) -> Double,
        tiebreak: (Int) -> Double = { _ in 0 },
        pairs: [Pair],
        threshold: Float
    ) -> Result {
        guard count > 0 else { return Result(kept: [], dropped: []) }

        let close = pairs.filter { $0.distance < threshold }.sorted { $0.distance < $1.distance }
        var isClose = Set<Int>()
        for p in close { isClose.insert(min(p.a, p.b) * count + max(p.a, p.b)) }

        // Complete linkage: merge two groups only if every cross pair is close.
        var groupOf = Array(0..<count)
        var members = (0..<count).map { [$0] }
        for p in close {
            let ga = groupOf[p.a], gb = groupOf[p.b]
            guard ga != gb else { continue }
            let linked = members[ga].allSatisfy { x in
                members[gb].allSatisfy { y in isClose.contains(min(x, y) * count + max(x, y)) }
            }
            guard linked else { continue }
            for y in members[gb] { groupOf[y] = ga }
            members[ga] += members[gb]
            members[gb] = []
        }

        func better(_ x: Int, than y: Int) -> Bool {
            let sx = score(x), sy = score(y)
            if sx != sy { return sx > sy }
            return tiebreak(x) > tiebreak(y)
        }
        var kept: [Int] = []
        var dropped: [Dropped] = []
        for group in members where !group.isEmpty {
            var best = group[0]
            for m in group.dropFirst() where better(m, than: best) { best = m }
            kept.append(best)
            for m in group where m != best {
                dropped.append(Dropped(index: m, keptRepresentative: best))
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

/// How eagerly Auto Build treats similar photos as duplicates. Thresholds are
/// feature-print distances, calibrated by eye on real photo sets: below ~0.30
/// is the same moment, 0.30–0.36 the same pose with a different expression,
/// and from ~0.37 a different shot of the same scene.
enum DuplicateSensitivity: String, CaseIterable, Codable {
    case off, exact, near, similar

    static let `default` = DuplicateSensitivity.near

    var threshold: Float {
        switch self {
        case .off:     return 0
        case .exact:   return 0.25
        case .near:    return 0.35
        case .similar: return 0.45
        }
    }

    var title: String {
        switch self {
        case .off:     return "Off"
        case .exact:   return "Repeats"
        case .near:    return "Near-repeats"
        case .similar: return "Similar shots"
        }
    }

    var explanation: String {
        switch self {
        case .off:     return "Keep every photo."
        case .exact:   return "Drop shots of the very same moment."
        case .near:    return "Also drop the same pose with a different expression."
        case .similar: return "Also drop different shots of the same scene."
        }
    }

    /// The (non-off) level closest to a raw threshold, e.g. one saved by an
    /// older build of the settings sheet.
    init(nearest threshold: Float) {
        self = [.exact, .near, .similar].min {
            abs($0.threshold - threshold) < abs($1.threshold - threshold)
        }!
    }
}
