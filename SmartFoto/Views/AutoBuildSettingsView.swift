import SwiftUI

/// Pre-build settings for Auto Build: page densities, target page count, live
/// duplicate sensitivity, and overall sort order. All previews use the analysis
/// already persisted on each `Asset` — no Vision is re-run here.
struct AutoBuildSettingsView: View {
    let assets: [Asset]
    let onBuild: (AutoLayoutOptions) -> Void
    let onCancel: () -> Void

    private static let sizeChoices = [1, 2, 3, 4, 6, 9, 12, 16]

    @State private var allowedSizes: Set<Int> = [1, 2, 3, 4]
    @State private var targetPages: Double = 20
    @State private var duplicates: DuplicateSensitivity = .default
    @State private var sortOrder: BookSortOrder = .date

    // Live de-dup preview: pairs are measured once (off-main) when the sheet
    // opens; switching levels only re-groups them.
    @State private var candidatePairs: [DuplicateGrouper.Pair]?
    @State private var keptCount: Int = 0

    private var sortedAllowed: [Int] { allowedSizes.sorted() }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Auto Build Settings").font(.title2).bold()

            // Photos per page
            VStack(alignment: .leading, spacing: 6) {
                Text("Photos per page").font(.headline)
                Text("Mix densities — heroes and grids in the same book.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(Self.sizeChoices, id: \.self) { size in
                        Toggle("\(size)", isOn: Binding(
                            get: { allowedSizes.contains(size) },
                            set: { on in
                                if on { allowedSizes.insert(size) }
                                else if allowedSizes.count > 1 { allowedSizes.remove(size) }
                            }
                        )).toggleStyle(.button)
                    }
                }
            }

            // Target page count
            VStack(alignment: .leading, spacing: 6) {
                Text("Target pages: \(Int(targetPages))").font(.headline)
                Slider(value: $targetPages, in: 20...200, step: 2)
            }

            // Duplicate sensitivity (live)
            VStack(alignment: .leading, spacing: 6) {
                Text("Skip duplicates").font(.headline)
                Picker("Skip duplicates", selection: $duplicates) {
                    ForEach(DuplicateSensitivity.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden()
                Text("\(duplicates.explanation) Keeps \(candidatePairs == nil ? "…" : "\(keptCount)") of \(assets.count) photos.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            // Sort order
            VStack(alignment: .leading, spacing: 6) {
                Text("Book order").font(.headline)
                Picker("Book order", selection: $sortOrder) {
                    Text("Date").tag(BookSortOrder.date)
                    Text("Name").tag(BookSortOrder.name)
                    Text("Quality").tag(BookSortOrder.quality)
                }.pickerStyle(.segmented).labelsHidden()
            }

            Divider()
            HStack {
                Text("≈ \(keptCount) photos · ~ \(Int(targetPages)) pages")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                Button("Build") { onBuild(makeOptions()) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(allowedSizes.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 460)
        .onAppear {
            targetPages = Double(min(200, max(20, AutoLayoutPlanner.suggestedPageCount(
                photoCount: assets.count, allowedSizes: sortedAllowed))))
            measurePairs()
        }
        .onChange(of: duplicates) { _, _ in recomputeKept() }
    }

    private func makeOptions() -> AutoLayoutOptions {
        var o = AutoLayoutOptions.default
        o.allowedPageSizes = sortedAllowed
        o.targetPageCount = Int(targetPages)
        o.duplicateDistanceThreshold = duplicates.threshold
        o.sortOrder = sortOrder
        return o
    }

    /// Measures every pair of persisted feature prints once, off-main, keeping
    /// those close enough to matter at the loosest level.
    private func measurePairs() {
        let prints = assets.map { $0.featurePrint }
        let maxThreshold = DuplicateSensitivity.allCases.map(\.threshold).max() ?? 0
        Task.detached(priority: .userInitiated) {
            let pairs = DuplicateGrouper.candidatePairs(
                count: prints.count,
                distance: { PhotoAnalyzer.vectorDistance(prints[$0], prints[$1]) },
                below: maxThreshold)
            await MainActor.run {
                candidatePairs = pairs
                recomputeKept()
            }
        }
    }

    /// Re-groups the measured pairs at the chosen level (cheap: no distances).
    private func recomputeKept() {
        guard let pairs = candidatePairs else { return }
        let scores = assets.map { $0.qualityScore ?? 0.5 }
        keptCount = DuplicateGrouper.dedupe(count: assets.count, score: { scores[$0] },
                                            pairs: pairs, threshold: duplicates.threshold).kept.count
    }
}
