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
    @State private var duplicateThreshold: Double = 0.35
    @State private var sortOrder: BookSortOrder = .date

    // Live de-dup preview.
    @State private var keptCount: Int = 0
    @State private var previewTask: Task<Void, Never>?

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
                Text("Duplicate sensitivity").font(.headline)
                Slider(value: $duplicateThreshold, in: 0.1...0.6)
                Text("Keeps \(keptCount) of \(assets.count) photos")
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
            recomputeKept()
        }
        .onChange(of: duplicateThreshold) { _, _ in recomputeKept() }
    }

    private func makeOptions() -> AutoLayoutOptions {
        var o = AutoLayoutOptions.default
        o.allowedPageSizes = sortedAllowed
        o.targetPageCount = Int(targetPages)
        o.duplicateDistanceThreshold = Float(duplicateThreshold)
        o.sortOrder = sortOrder
        return o
    }

    /// Recompute kept-photo count off-main (debounced) from persisted prints.
    private func recomputeKept() {
        previewTask?.cancel()
        let prints = assets.map { $0.featurePrint }
        let scores = assets.map { $0.qualityScore ?? 0.5 }
        let count = assets.count
        let threshold = Float(duplicateThreshold)
        previewTask = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 120_000_000) // 120ms debounce
            if Task.isCancelled { return }
            let kept = DuplicateGrouper.keptCount(
                count: count,
                score: { scores[$0] },
                distance: { PhotoAnalyzer.vectorDistance(prints[$0], prints[$1]) },
                threshold: threshold)
            await MainActor.run { self.keptCount = kept }
        }
    }
}
