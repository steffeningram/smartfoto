import Foundation

/// Pure near-duplicate grouping. Given pairwise distances (smaller = more
/// similar), it forms connected groups of items within `threshold` of each
/// other and keeps the highest-scored member per group. Independent of Vision
/// so it can be unit-tested with a synthetic distance closure; `AutoBuildService`
/// supplies a closure backed by `VNFeaturePrintObservation.computeDistance`.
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

    static func dedupe(
        count: Int,
        score: (Int) -> Double,
        distance: (Int, Int) -> Float,
        threshold: Float
    ) -> Result {
        guard count > 0 else { return Result(kept: [], dropped: []) }

        // Union-find to merge items linked by a sub-threshold distance.
        var parent = Array(0..<count)
        func find(_ x: Int) -> Int {
            var r = x
            while parent[r] != r { parent[r] = parent[parent[r]]; r = parent[r] }
            return r
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }
        if count > 1 {
            for i in 0..<(count - 1) {
                for j in (i + 1)..<count where distance(i, j) < threshold {
                    union(i, j)
                }
            }
        }

        // Bucket by group root, pick the best-scored representative per bucket.
        var groups: [Int: [Int]] = [:]
        for i in 0..<count { groups[find(i), default: []].append(i) }

        var kept: [Int] = []
        var dropped: [Dropped] = []
        for (_, members) in groups {
            let best = members.max { score($0) < score($1) }!
            kept.append(best)
            for m in members where m != best {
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
