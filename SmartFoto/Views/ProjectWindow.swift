import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ProjectWindow

/// The main editing window for a single SmartFoto document.
///
/// Uses a three-column `NavigationSplitView`:
/// - **Sidebar**  – `PhotoTrayView`: imported assets / import button
/// - **Content**  – `LayoutPickerBar` (count-matched layout templates for the active
///   page) on top of `SpreadCanvasView`: the spread currently selected in the
///   filmstrip. Shows a "select a spread" placeholder when nothing is selected.
/// - **Detail**   – Settings/info inspector:
///     - `SelectedPhotoInspector` (zoom control, only when a photo is selected)
///     - `BookSetupInspector` (book size / cover / paper)
/// - **Bottom**   – `SpreadFilmstripView`: horizontal page-preview navigator with
///   spread add/duplicate/delete controls and the page-count badge.
///
/// ### Selection model
/// `selectedSpreadIndex: Int?` is owned here and threaded as a `Binding` into
/// `SpreadFilmstripView` (click to select), `SpreadCanvasView`, and
/// `LayoutPickerBar`. `selectedFrameID: UUID?` tracks which `PhotoFrame` is
/// active for pan/zoom gestures; `selectedPageSide` tracks which page ↑/↓ targets.
struct ProjectWindow: View {

    @Binding var document: SmartFotoDocument

    /// Shown on first open when the project has no spreads configured.
    @State private var showNewBookSheet: Bool

    /// Index (into `document.project.spreads`) of the spread shown in the canvas.
    @State private var selectedSpreadIndex: Int? = nil

    /// UUID of the frame that is currently selected for pan/zoom interaction.
    @State private var selectedFrameID: UUID? = nil

    /// Which page of the selected spread is active for layout switching.
    @State private var selectedPageSide: PageSide = .left

    /// Whether the canvas owns keyboard focus (drives ↑/↓ template and ←/→ spread
    /// switching via `.onKeyPress`).
    @FocusState private var canvasFocused: Bool

    /// Owns the undo/redo history for this window.
    @StateObject private var editor = DocumentEditor()

    /// Debounce timer that ends the coalesced scroll-zoom interaction after the
    /// wheel goes idle, so a burst of ticks collapses into one undo step.
    @State private var scrollZoomEndWork: DispatchWorkItem? = nil

    // MARK: - Export state

    /// Preflight issues found before the last export attempt.
    @State private var preflightIssues: [PreflightIssue] = []

    /// Controls presentation of the preflight warning sheet.
    @State private var showPreflightSheet: Bool = false

    /// Controls presentation of the export preview sheet.
    @State private var showExportPreview: Bool = false

    /// URL of the last successfully exported interior PDF (shown in the preview sheet).
    @State private var exportedPDFURL: URL? = nil

    /// URL of the last successfully exported cover PDF (reported in the status bar).
    @State private var exportedCoverURL: URL? = nil

    /// One-line status message shown below the toolbar (cleared after 4 s).
    @State private var exportStatusMessage: String? = nil

    /// Pending auto-clear of `exportStatusMessage`; replaced by each new message
    /// so an older timer can't clear a newer message early.
    @State private var statusClearWork: DispatchWorkItem? = nil

    /// True while an export runs on a background thread (drives the progress sheet).
    @State private var isExporting: Bool = false

    /// Per-page export progress: pages rendered so far and the total.
    @State private var exportCompleted: Int = 0
    @State private var exportTotal: Int = 0

    // MARK: - Auto Build state

    /// True while the on-device auto-build pipeline is composing the book
    /// (reusing analysis persisted at import; no re-analysis).
    @State private var isAutoBuilding: Bool = false

    /// The reviewable suggestion produced by the last auto-build run.
    @State private var autoBuildSuggestion: AutoBuildSuggestion?

    /// True while the Auto Build settings sheet is shown.
    @State private var showAutoBuildSettings: Bool = false

    /// The settings of the build under review; saved to the document when the
    /// suggestion is applied.
    @State private var autoBuildPreferences: AutoBuildPreferences?

    // MARK: - Init

    init(document: Binding<SmartFotoDocument>) {
        self._document = document
        // Show NewBookSheet only for documents created fresh in this session
        // (via DocumentGroup's `init()`), never for documents opened from disk.
        // Using an explicit in-memory flag avoids the previous heuristic
        // (`assets.isEmpty && title == "Untitled Book"`), which re-triggered the
        // sheet on real saved books and risked wiping them via "Create Book".
        _showNewBookSheet = State(initialValue: document.wrappedValue.isNewlyCreated)
    }

    // MARK: - Derived

    private var spreads: [Spread] { document.project.spreads }

    // MARK: - Body

    var body: some View {
        editor.bind(get: { document.project }, set: { document.project = $0 })
        return NavigationSplitView {
            // Left pane: photo tray
            PhotoTrayView(document: $document)
                .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 260)
        } content: {
            // Centre pane: spread canvas (or selection prompt)
            canvasContent
                .navigationSplitViewColumnWidth(min: 400, ideal: 700)
        } detail: {
            // Right pane: stacked inspector panels
            inspectorStack
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 340)
        }
        .navigationTitle(document.project.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showAutoBuildSettings = true
                } label: {
                    Label("Auto Build", systemImage: "sparkles")
                }
                .help("Rank photos and generate spreads automatically")
                .disabled(isAutoBuilding || document.project.assets.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showSoftProof()
                } label: {
                    Label("Soft Proof", systemImage: "doc.text.magnifyingglass")
                }
                .help("Review print-quality issues (resolution, safe margins)")
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    beginExport()
                } label: {
                    Label("Export PDF", systemImage: "arrow.up.doc.fill")
                }
                .help("Export book as PDF/X-3")
            }
        }
        .sheet(isPresented: $showNewBookSheet) {
            NewBookSheet(document: $document, isPresented: $showNewBookSheet)
        }
        .sheet(isPresented: $showPreflightSheet) {
            SoftProofView(issues: preflightIssues, document: document) {
                // "Export" / "Export Anyway" — proceed to the save panel.
                presentSavePanel()
            }
        }
        .sheet(isPresented: $showExportPreview) {
            if let url = exportedPDFURL {
                ExportPreviewView(pdfURL: url)
            }
        }
        .sheet(isPresented: $isExporting) {
            ExportProgressView(completed: exportCompleted, total: exportTotal)
                .interactiveDismissDisabled(true)
        }
        .sheet(isPresented: $showAutoBuildSettings) {
            AutoBuildSettingsView(
                assets: document.project.assets,
                spec: document.project.spec,
                initial: document.project.autoBuildSettings,
                onBuild: { prefs in
                    showAutoBuildSettings = false
                    autoBuildPreferences = prefs
                    runAutoBuild(options: prefs.options())
                },
                onCancel: { showAutoBuildSettings = false }
            )
        }
        .sheet(isPresented: Binding(
            get: { autoBuildSuggestion != nil },
            set: { if !$0 { autoBuildSuggestion = nil } }
        )) {
            if let suggestion = autoBuildSuggestion {
                AutoBuildSuggestionView(
                    suggestion: suggestion,
                    document: $document,
                    onApply: { included in applyAutoBuild(suggestion, including: included) },
                    onCancel: { autoBuildSuggestion = nil }
                )
            }
        }
        .overlay {
            if isAutoBuilding {
                ProgressView("Composing your book…")
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if let msg = exportStatusMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(NSColor.windowBackgroundColor).opacity(0.9))
                }
                SpreadFilmstripView(
                    document: $document,
                    selectedSpreadIndex: $selectedSpreadIndex
                )
            }
        }
        .environmentObject(editor)
        .focusedSceneValue(\.documentEditor, editor)
    }

    // MARK: - Canvas

    @ViewBuilder
    private var canvasContent: some View {
        if let idx = selectedSpreadIndex, idx < spreads.count {
            VStack(spacing: 0) {
                // Layout templates live on top of the book preview.
                LayoutPickerBar(
                    document: $document,
                    spreadIndex: idx,
                    activeSide: $selectedPageSide
                )

                SpreadCanvasView(
                    document: $document,
                    spreadIndex: idx,
                    selectedFrameID: $selectedFrameID,
                    selectedPageSide: $selectedPageSide
                )
                // Scroll-wheel zoom for the selected photo (see ScrollZoomCatcher).
                .background(
                    ScrollZoomCatcher(
                        isActive: selectedFrameID != nil,
                        onZoom: { applyScrollZoom($0) }
                    )
                )
                // Keyboard layout switching: ↑/↓ swaps the active page's template
                // (count-matched), ←/→ moves between spreads. Requires canvas focus.
                .focusable()
                .focused($canvasFocused)
                .onAppear { canvasFocused = true }
                .onChange(of: selectedSpreadIndex) { _, _ in canvasFocused = true }
                .onKeyPress(.upArrow)    { cycleTemplate(by: -1); return .handled }
                .onKeyPress(.downArrow)  { cycleTemplate(by:  1); return .handled }
                .onKeyPress(.leftArrow)  { cycleSpread(by: -1);   return .handled }
                .onKeyPress(.rightArrow) { cycleSpread(by:  1);   return .handled }
            }
        } else {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("Select a spread in the strip below to start editing")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(NSColor.underPageBackgroundColor))
        }
    }

    // MARK: - Inspector stack

    /// The right inspector. Laid out as plain sibling panels (NOT a `ScrollView`
    /// wrapping other scrollables): the template grid and the `Form`-based book
    /// setup each scroll within their own bounded region. Nesting them inside an
    /// outer `ScrollView` previously caused a layout cycle that hung/crashed the
    /// app while scrolling the template gallery.
    @ViewBuilder
    private var inspectorStack: some View {
        VStack(spacing: 0) {
            // The right panel is now settings/info only — layout templates moved to
            // the top `LayoutPickerBar`. When a photo is selected, a Selected-Photo
            // section (zoom) sits above Book Setup; otherwise Book Setup fills the
            // column.
            if let scaleBinding = selectedFrameScaleBinding {
                SelectedPhotoInspector(
                    scale: scaleBinding,
                    zoomRange: SelectedPhotoInspector.defaultZoomRange,
                    effectiveDPI: selectedFrameEffectiveDPI,
                    onReset: resetSelectedFrameZoom,
                    onEditingChanged: { editing in
                        if editing { editor.beginInteraction("Zoom Photo") }
                        else { editor.endInteraction() }
                    }
                )
                Divider()
                BookSetupInspector(document: $document)
                    .frame(maxHeight: .infinity)
            } else {
                BookSetupInspector(document: $document)
            }
        }
        .navigationTitle("Inspector")
    }

    // MARK: - Keyboard Layout Switching

    /// ↑/↓: switch the active page to the next/previous template among those that
    /// fit its current photo count (so no photo is dropped). Crops are preserved.
    private func cycleTemplate(by step: Int) {
        guard let idx = selectedSpreadIndex, idx < spreads.count else { return }
        editor.perform("Change Layout") {
            let page = selectedPageSide == .left
                ? document.project.spreads[idx].leftPage
                : document.project.spreads[idx].rightPage
            let template = LayoutTemplate.cycle(
                fromID: page.templateID,
                photoCount: page.photoCount,
                by: step
            )
            switch selectedPageSide {
            case .left:  document.project.spreads[idx].leftPage.applyTemplate(template)
            case .right: document.project.spreads[idx].rightPage.applyTemplate(template)
            }
        }
    }

    /// ←/→: move the selection to the previous/next spread (clamped to range).
    private func cycleSpread(by step: Int) {
        guard !spreads.isEmpty else { return }
        let current = selectedSpreadIndex ?? 0
        let next = min(max(current + step, 0), spreads.count - 1)
        if next != selectedSpreadIndex {
            selectedSpreadIndex = next
        }
    }

    // MARK: - Selected Photo (zoom)

    /// Resolves the selected frame's location within the current spread, searching
    /// both pages so it stays correct regardless of `selectedPageSide`.
    private var selectedFrameLocation: (side: PageSide, index: Int)? {
        guard let frameID = selectedFrameID,
              let idx = selectedSpreadIndex, idx < spreads.count else { return nil }
        let spread = document.project.spreads[idx]
        if let i = spread.leftPage.frames.firstIndex(where: { $0.id == frameID }) {
            return (.left, i)
        }
        if let i = spread.rightPage.frames.firstIndex(where: { $0.id == frameID }) {
            return (.right, i)
        }
        return nil
    }

    /// A bounds-checked binding into the selected frame, or `nil` if none is selected.
    private var selectedFrameBinding: Binding<PhotoFrame>? {
        guard let idx = selectedSpreadIndex, idx < spreads.count,
              let loc = selectedFrameLocation else { return nil }
        return Binding(
            get: {
                guard idx < document.project.spreads.count else {
                    return PhotoFrame.makeEmpty(slotIndex: loc.index)
                }
                let s = document.project.spreads[idx]
                let frames = loc.side == .left ? s.leftPage.frames : s.rightPage.frames
                guard loc.index < frames.count else {
                    return PhotoFrame.makeEmpty(slotIndex: loc.index)
                }
                return frames[loc.index]
            },
            set: { newValue in
                guard idx < document.project.spreads.count else { return }
                switch loc.side {
                case .left:
                    guard loc.index < document.project.spreads[idx].leftPage.frames.count else { return }
                    document.project.spreads[idx].leftPage.frames[loc.index] = newValue
                case .right:
                    guard loc.index < document.project.spreads[idx].rightPage.frames.count else { return }
                    document.project.spreads[idx].rightPage.frames[loc.index] = newValue
                }
            }
        )
    }

    /// The selected frame's source image pixel size, if it has an assigned asset.
    private var selectedFrameImagePixelSize: CGSize? {
        guard let frame = selectedFrameBinding?.wrappedValue,
              let assetID = frame.assetID,
              let asset = document.project.assets.first(where: { $0.id == assetID })
        else { return nil }
        return CGSize(width: CGFloat(asset.pixelWidth), height: CGFloat(asset.pixelHeight))
    }

    /// Aspect ratio (w/h) of the selected frame's slot, used to clamp zoom offsets.
    private var selectedFrameAspect: CGFloat? {
        guard let idx = selectedSpreadIndex, idx < spreads.count,
              let loc = selectedFrameLocation else { return nil }
        let page = loc.side == .left
            ? document.project.spreads[idx].leftPage
            : document.project.spreads[idx].rightPage
        guard loc.index < page.frames.count else { return nil }
        let slot = page.frames[loc.index].slotIndex
        guard let r = page.normalizedSlotRect(slot, spacing: document.project.spacing) else { return nil }
        let trim = document.project.spec.trimSize
        let w = r.width  * trim.width
        let h = r.height * trim.height
        guard w > 0, h > 0 else { return nil }
        return CGFloat(w / h)
    }

    /// A `Binding<Double>` for the selected frame's zoom (`transform.scale`). On set
    /// it clamps via `CanvasGeometry.clampedZoomTransform` so coverage/offset stay
    /// valid (frame size is supplied as an aspect-only proxy, which is all the
    /// clamp math needs).
    private var selectedFrameScaleBinding: Binding<Double>? {
        guard let frameBinding = selectedFrameBinding,
              frameBinding.wrappedValue.assetID != nil else { return nil }
        let imgSize = selectedFrameImagePixelSize ?? CGSize(width: 1, height: 1)
        let aspect = selectedFrameAspect ?? 1
        let frameProxy = CGSize(width: max(aspect, 0.01), height: 1)
        return Binding(
            get: { frameBinding.wrappedValue.transform.scale },
            set: { newScale in
                var t = frameBinding.wrappedValue.transform
                t.scale = newScale
                frameBinding.wrappedValue.transform = CanvasGeometry.clampedZoomTransform(
                    t, imagePixelSize: imgSize, frameSize: frameProxy
                )
            }
        )
    }

    /// Effective DPI of the selected photo at its current crop/zoom, for the info row.
    private var selectedFrameEffectiveDPI: Double? {
        guard let frame = selectedFrameBinding?.wrappedValue,
              let assetID = frame.assetID,
              let asset = document.project.assets.first(where: { $0.id == assetID }),
              let idx = selectedSpreadIndex, idx < spreads.count,
              let loc = selectedFrameLocation else { return nil }
        let page = loc.side == .left
            ? document.project.spreads[idx].leftPage
            : document.project.spreads[idx].rightPage
        guard loc.index < page.frames.count else { return nil }
        let slot = page.frames[loc.index].slotIndex
        guard let r = page.normalizedSlotRect(slot, spacing: document.project.spacing) else { return nil }
        let trim = document.project.spec.trimSize
        return ExportPreflight.effectiveDPI(
            frame: frame,
            asset: asset,
            frameWidthInches: r.width * trim.width,
            frameHeightInches: r.height * trim.height
        )
    }

    /// Resets the selected frame to aspect-fill (no zoom/pan).
    private func resetSelectedFrameZoom() {
        editor.perform("Reset Crop") {
            selectedFrameBinding?.wrappedValue.transform = .identity
        }
    }

    /// Applies a scroll-wheel delta to the selected photo's zoom. The binding's
    /// setter re-clamps coverage/offset; we cap the maximum here. Coalesces a
    /// burst of wheel ticks into a single undo step via a trailing debounce
    /// that ends the interaction after the wheel goes idle.
    private func applyScrollZoom(_ delta: CGFloat) {
        guard let scaleBinding = selectedFrameScaleBinding else { return }
        editor.beginInteraction("Zoom Photo")
        let range = SelectedPhotoInspector.defaultZoomRange
        let factor = 1.0 + Double(delta) * 0.01
        let proposed = scaleBinding.wrappedValue * factor
        scaleBinding.wrappedValue = min(max(proposed, range.lowerBound), range.upperBound)

        scrollZoomEndWork?.cancel()
        let work = DispatchWorkItem { editor.endInteraction() }
        scrollZoomEndWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    // MARK: - Export Pipeline

    /// Runs preflight against the current document.
    private func currentPreflightIssues() -> [PreflightIssue] {
        let project = document.project
        let interiorSpreads = project.spreads.filter { !$0.isCover }
        let assetMap: [UUID: Asset] = Dictionary(
            uniqueKeysWithValues: project.assets.map { ($0.id, $0) }
        )
        return ExportPreflight.run(
            project: project,
            interiorSpreads: interiorSpreads,
            assetMap: assetMap
        )
    }

    /// Step 1: Run preflight. If issues exist, show the soft-proof review; otherwise
    /// go straight to the save panel.
    private func beginExport() {
        let issues = currentPreflightIssues()
        // Only interrupt with the review for actionable issues (warnings/errors).
        // Info-only findings (e.g. the computed spine width) don't block export.
        let needsConfirmation = issues.contains { $0.severity == .warning || $0.severity == .error }
        if needsConfirmation {
            preflightIssues = issues
            showPreflightSheet = true
        } else {
            presentSavePanel()
        }
    }

    // MARK: - Auto Build

    /// Kicks off the on-device auto-build pipeline with the chosen settings and
    /// shows the review sheet. Reuses analysis persisted at import — no re-analysis.
    private func runAutoBuild(options: AutoLayoutOptions) {
        isAutoBuilding = true
        let service = AutoBuildService()
        Task {
            let suggestion = await service.buildSuggestion(for: document, options: options)
            autoBuildSuggestion = suggestion
            isAutoBuilding = false
        }
    }

    /// Applies the reviewed suggestion. Photos the user chose to include are
    /// added by re-planning with them (reusing this run's analysis), then the
    /// result is applied directly.
    private func applyAutoBuild(_ suggestion: AutoBuildSuggestion, including included: Set<UUID>) {
        guard !included.isEmpty else { return applyAutoBuild(suggestion) }
        autoBuildSuggestion = nil
        isAutoBuilding = true
        var snapshot = document
        merge(suggestion.refreshedAssets, into: &snapshot.project)
        let options = (autoBuildPreferences ?? AutoBuildPreferences()).options()
        Task {
            var replanned = await AutoBuildService().buildSuggestion(for: snapshot, options: options,
                                                                     forcedIncludes: included)
            replanned.refreshedAssets = suggestion.refreshedAssets + replanned.refreshedAssets
            isAutoBuilding = false
            applyAutoBuild(replanned)
        }
    }

    /// Writes re-analysed assets back by id.
    private func merge(_ refreshed: [Asset], into project: inout BookProject) {
        for asset in refreshed {
            if let i = project.assets.firstIndex(where: { $0.id == asset.id }) { project.assets[i] = asset }
        }
    }

    /// Replaces the document's spreads with the planned ones (cover preserved by
    /// the planner) and dismisses the review sheet.
    private func applyAutoBuild(_ suggestion: AutoBuildSuggestion) {
        editor.perform("Auto Build") {
            document.project.spreads = suggestion.plannedSpreads
            if let autoBuildPreferences { document.project.autoBuildSettings = autoBuildPreferences }
            merge(suggestion.refreshedAssets, into: &document.project)
        }
        autoBuildSuggestion = nil
    }

    /// On-demand soft proof from the toolbar: always shows the review, even when
    /// there are no issues (so the user can confirm everything is print-ready).
    private func showSoftProof() {
        preflightIssues = currentPreflightIssues()
        showPreflightSheet = true
    }

    /// Step 2: Present NSSavePanel so the user picks a destination URL.
    ///
    /// The user picks a single base file (e.g. `MyBook.pdf`). The exporter will
    /// write two files in the same directory:
    ///   • `MyBook-pages.pdf`  — interior pages (PDF/X-3, one page per interior page)
    ///   • `MyBook-cover.pdf`  — cover sheet (PDF/X-3, single wide page)
    ///
    /// This matches Blurb's upload workflow, which requires two separate PDF files.
    private func presentSavePanel() {
        let panel = NSSavePanel()
        panel.title                 = "Export PDF/X-3"
        panel.message               = "Choose a location. Two files will be created: <name>-pages.pdf and <name>-cover.pdf."
        panel.nameFieldStringValue  = "\(document.project.title).pdf"
        panel.allowedContentTypes   = [.pdf]
        panel.canCreateDirectories  = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        performExport(to: url)
    }

    /// Step 3: Run the exporter for both interior pages and the cover.
    ///
    /// The user-chosen URL is used as a base name. The exporter writes:
    ///   • `<base>-pages.pdf`  — interior pages
    ///   • `<base>-cover.pdf`  — cover sheet
    ///
    /// Both files land in the same directory as the chosen URL, following Blurb's
    /// two-file upload workflow.
    ///
    /// Runs the (CPU-heavy) PDF rendering on a background queue and shows a
    /// per-page progress sheet so the window never appears frozen. The document is
    /// a value type, so the background closure works on an isolated snapshot copy;
    /// all UI state is updated back on the main queue.
    private func performExport(to url: URL) {
        let dir          = url.deletingLastPathComponent()
        let baseName     = url.deletingPathExtension().lastPathComponent
        let pagesURL     = dir.appendingPathComponent("\(baseName)-pages.pdf")
        let coverURL     = dir.appendingPathComponent("\(baseName)-cover.pdf")

        let snapshot     = document   // value-type copy, safe to use off-main
        let totalPages   = snapshot.project.spreads.filter { !$0.isCover }.count * 2

        exportCompleted = 0
        exportTotal     = max(totalPages, 1)
        isExporting     = true

        DispatchQueue.global(qos: .userInitiated).async {
            var failure: String?
            do {
                try PDFExporter.export(document: snapshot, to: pagesURL) { completed, total in
                    DispatchQueue.main.async {
                        exportCompleted = completed
                        exportTotal     = max(total, 1)
                    }
                }
            } catch {
                failure = error.localizedDescription
            }

            var coverNote = ""
            var producedCoverURL: URL?
            if failure == nil {
                do {
                    try PDFExporter.exportCover(document: snapshot, to: coverURL)
                    producedCoverURL = coverURL
                    coverNote = " Cover: \(coverURL.lastPathComponent)"
                } catch PDFExportError.noCoverSpread {
                    coverNote = " (no cover spread — cover PDF skipped)"
                } catch {
                    coverNote = " Cover export failed: \(error.localizedDescription)"
                }
            }

            DispatchQueue.main.async {
                isExporting = false
                if let failure {
                    setStatus("Interior export failed: \(failure)")
                    let alert = NSAlert()
                    alert.messageText     = "Interior Export Failed"
                    alert.informativeText = failure
                    alert.alertStyle      = .critical
                    alert.runModal()
                    return
                }
                exportedCoverURL  = producedCoverURL
                exportedPDFURL    = pagesURL
                showExportPreview = true
                setStatus("Exported \(pagesURL.lastPathComponent).\(coverNote)")
            }
        }
    }

    /// Shows a transient status message that disappears after 4 seconds.
    private func setStatus(_ message: String) {
        exportStatusMessage = message
        statusClearWork?.cancel()
        let work = DispatchWorkItem { exportStatusMessage = nil }
        statusClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }
}
