import SwiftUI

/// Pre-build layout settings for Auto Build: book order, page densities, a
/// target page count limited to what the photos can actually fill, duplicate
/// skipping, hero pages and the cover photo. Starts from the settings saved in
/// the document. All previews use the analysis already persisted on each
/// `Asset` — no Vision is re-run here.
struct AutoBuildSettingsView: View {
    let assets: [Asset]
    let spec: BookSpec
    let initial: AutoBuildPreferences?
    let onBuild: (AutoBuildPreferences) -> Void
    let onCancel: () -> Void

    private static let sizeChoices = [1, 2, 3, 4, 6, 9, 12, 16]

    @State private var prefs = AutoBuildPreferences()
    @State private var targetPages: Double = 20

    // Live de-dup preview: pairs are measured once (off-main) when the sheet
    // opens; moving the slider only re-groups them.
    @State private var candidatePairs: [DuplicateGrouper.Pair]?
    @State private var keptIndices: [Int] = []

    private var keptCount: Int { candidatePairs == nil ? assets.count : keptIndices.count }

    /// Pages the kept photos can fill at the chosen sizes (each scene starts a
    /// new page), within Blurb's limits for this book, in even steps.
    private var pageRange: ClosedRange<Int> {
        let kept = keptIndices.map { assets[$0] }
        let scored = kept.map {
            ScoredAsset(assetID: $0.id, captureDate: $0.captureDate, score: $0.qualityScore ?? 0.5,
                        name: $0.originalFileName)
        }
        let scenes = AutoBuildService.makeScenes(scored, options: prefs.options())
        let fits = AutoLayoutPlanner.feasiblePageRange(sceneSizes: scenes.map(\.count),
                                                       allowedSizes: prefs.allowedPageSizes)
        let lower = max(BookSpec.minPages, evenUp(fits.lowerBound))
        let upper = max(lower, min(spec.maxPages(), fits.upperBound) / 2 * 2)
        return lower...upper
    }

    /// Fewest pages the photos need, before Blurb's limits.
    private var minimumPagesNeeded: Int {
        AutoLayoutPlanner.feasiblePageRange(photoCount: keptCount, allowedSizes: prefs.allowedPageSizes).lowerBound
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Auto Build Settings").font(.title2).bold()

            section("Book order") {
                Picker("Book order", selection: $prefs.sortOrder) {
                    Text("Date").tag(BookSortOrder.date)
                    Text("Name").tag(BookSortOrder.name)
                    Text("Quality").tag(BookSortOrder.quality)
                }.pickerStyle(.segmented).labelsHidden()
            }

            section("Photos per page", caption: "Mix densities — heroes and grids in the same book.") {
                HStack(spacing: 8) {
                    ForEach(Self.sizeChoices, id: \.self) { size in
                        Toggle("\(size)", isOn: Binding(
                            get: { prefs.allowedPageSizes.contains(size) },
                            set: { on in
                                if on { prefs.allowedPageSizes = (prefs.allowedPageSizes + [size]).sorted() }
                                else if prefs.allowedPageSizes.count > 1 { prefs.allowedPageSizes.removeAll { $0 == size } }
                            }
                        )).toggleStyle(.button)
                    }
                }
            }

            section("Pages: \(Int(targetPages))", caption: pageCaption) {
                if pageRange.lowerBound < pageRange.upperBound {
                    Slider(value: $targetPages,
                           in: Double(pageRange.lowerBound)...Double(pageRange.upperBound), step: 2)
                }
            }

            section("Photos: \(candidatePairs == nil ? "…" : "\(keptCount)") of \(assets.count)",
                    caption: similarCaption) {
                Toggle("Leave out similar shots", isOn: Binding(
                    get: { prefs.similarPhotos > 0 },
                    set: { prefs.similarPhotos = $0 ? SimilarPhotos.default : 0 }))
                if prefs.similarPhotos > 0 {
                    Slider(value: Binding(get: { Double(prefs.similarPhotos) },
                                          set: { prefs.similarPhotos = Float($0) }),
                           in: Double(SimilarPhotos.range.lowerBound)...Double(SimilarPhotos.range.upperBound)) {
                        Text("Similar shots")
                    } minimumValueLabel: {
                        Text("Only repeats").font(.caption)
                    } maximumValueLabel: {
                        Text("Fewer photos").font(.caption)
                    }
                    .labelsHidden()
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Give standout photos a page of their own", isOn: $prefs.heroPages)
                    .disabled(!prefs.allowedPageSizes.contains(1))
                    .help(prefs.allowedPageSizes.contains(1)
                          ? "Photos scoring well above the rest of their scene get a full page."
                          : "Allow 1 photo per page to use hero pages.")
                Toggle("Put the best photo on the cover", isOn: $prefs.fillCover)
                    .help("Only when the front cover has no photo yet.")
            }

            Divider()
            HStack {
                Text("≈ \(keptCount) photos · \(Int(targetPages)) pages")
                    .font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Build") { onBuild(chosen) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(prefs.allowedPageSizes.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 480)
        .onAppear {
            prefs = initial ?? AutoBuildPreferences()
            keptIndices = Array(assets.indices)
            let suggested = prefs.targetPageCount ?? AutoLayoutPlanner.suggestedPageCount(
                photoCount: assets.count, allowedSizes: prefs.allowedPageSizes)
            targetPages = Double(clamped(suggested))
            measurePairs()
        }
        .onChange(of: prefs.similarPhotos) { _, _ in recomputeKept() }
        .onChange(of: pageRange) { _, _ in targetPages = Double(clamped(Int(targetPages))) }
    }

    private var chosen: AutoBuildPreferences {
        var p = prefs
        p.targetPageCount = Int(targetPages)
        return p
    }

    private var similarCaption: String {
        let left = assets.count - keptCount
        let summary = candidatePairs == nil || prefs.similarPhotos == 0 ? ""
            : " \(left) similar \(left == 1 ? "shot" : "shots") left out; each looks like a better one that stays."
        return SimilarPhotos.explanation(prefs.similarPhotos) + summary
    }

    private var pageCaption: String {
        let r = pageRange
        if minimumPagesNeeded > spec.maxPages() {
            return "\(keptCount) photos need at least \(minimumPagesNeeded) pages at up to \(prefs.allowedPageSizes.max() ?? 1) per page, more than this book's \(spec.maxPages()). Allow more photos per page or leave out more similar shots."
        }
        if r.lowerBound == r.upperBound {
            return "These photos fill exactly \(r.lowerBound) pages at the chosen sizes."
        }
        return "These photos fit in \(r.lowerBound)–\(r.upperBound) pages at the chosen sizes."
    }

    private func clamped(_ pages: Int) -> Int {
        min(max(evenUp(pages), pageRange.lowerBound), pageRange.upperBound)
    }

    private func evenUp(_ n: Int) -> Int { n % 2 == 0 ? n : n + 1 }

    @ViewBuilder
    private func section<Content: View>(_ title: String, caption: String? = nil,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            content()
            if let caption {
                Text(caption).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Measures every pair of persisted feature prints once, off-main, keeping
    /// those close enough to matter at the loosest level.
    private func measurePairs() {
        let prints = assets.map { $0.featurePrint }
        let order = DuplicateGrouper.ShootingOrder(dates: assets.map(\.captureDate),
                                                   names: assets.map(\.originalFileName))
        Task.detached(priority: .userInitiated) {
            let pairs = DuplicateGrouper.candidatePairs(
                count: prints.count,
                distance: { PhotoAnalyzer.vectorDistance(prints[$0], prints[$1]) },
                order: order,
                below: SimilarPhotos.range.upperBound)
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
        let faces = assets.map { $0.faceQuality ?? 0 }
        keptIndices = DuplicateGrouper.dedupe(count: assets.count, score: { scores[$0] },
                                              tiebreak: { faces[$0] }, pairs: pairs,
                                              threshold: prefs.similarPhotos).kept
    }
}
