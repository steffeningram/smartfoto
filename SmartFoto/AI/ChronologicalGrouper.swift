import Foundation

/// Pure clustering of scored photos into chronological "scenes" by capture-date
/// gaps. Photos without a `captureDate` are kept together as a trailing scene so
/// they are never interleaved with dated shots in an arbitrary order.
enum ChronologicalGrouper {

    static func cluster(_ items: [ScoredAsset], gapSeconds: TimeInterval) -> [[ScoredAsset]] {
        guard !items.isEmpty else { return [] }

        let dated = items.filter { $0.captureDate != nil }
            .sorted { $0.captureDate! < $1.captureDate! }
        let undated = items.filter { $0.captureDate == nil }

        var scenes: [[ScoredAsset]] = []
        var current: [ScoredAsset] = []
        var lastDate: Date?

        for item in dated {
            let date = item.captureDate!
            if let last = lastDate, date.timeIntervalSince(last) > gapSeconds {
                scenes.append(current)
                current = []
            }
            current.append(item)
            lastDate = date
        }
        if !current.isEmpty { scenes.append(current) }
        if !undated.isEmpty { scenes.append(undated) }
        return scenes
    }
}
