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
    @State var showNewBookSheet: Bool

    /// Index (into `document.project.spreads`) of the spread shown in the canvas.
    @State var selectedSpreadIndex: Int? = nil

    /// UUID of the frame that is currently selected for pan/zoom interaction.
    @State var selectedFrameID: UUID? = nil

    /// Which page of the selected spread is active for layout switching.
    @State var selectedPageSide: PageSide = .left

    /// Whether the canvas owns keyboard focus (drives ↑/↓ template and ←/→ spread
    /// switching via `.onKeyPress`).
    @FocusState private var canvasFocused: Bool

    /// Owns the undo/redo history for this window.
    @StateObject var editor = DocumentEditor()

    /// Debounce timer that ends the coalesced scroll-zoom interaction after the
    /// wheel goes idle, so a burst of ticks collapses into one undo step.
    @State var scrollZoomEndWork: DispatchWorkItem? = nil

    // MARK: - Export state

    /// Preflight issues found before the last export attempt.
    @State var preflightIssues: [PreflightIssue] = []

    /// Controls presentation of the preflight warning sheet.
    @State var showPreflightSheet: Bool = false

    /// Controls presentation of the export preview sheet.
    @State var showExportPreview: Bool = false

    /// URL of the last successfully exported interior PDF (shown in the preview sheet).
    @State var exportedPDFURL: URL? = nil

    /// URL of the last successfully exported cover PDF (reported in the status bar).
    @State var exportedCoverURL: URL? = nil

    /// One-line status message shown below the toolbar (cleared after 4 s).
    @State var exportStatusMessage: String? = nil

    /// Pending auto-clear of `exportStatusMessage`; replaced by each new message
    /// so an older timer can't clear a newer message early.
    @State var statusClearWork: DispatchWorkItem? = nil

    /// True while an export runs on a background thread (drives the progress sheet).
    @State var isExporting: Bool = false

    /// Per-page export progress: pages rendered so far and the total.
    @State var exportCompleted: Int = 0
    @State var exportTotal: Int = 0

    // MARK: - Auto Build state

    /// True while the on-device auto-build pipeline is composing the book
    /// (reusing analysis persisted at import; no re-analysis).
    @State var isAutoBuilding: Bool = false

    /// The reviewable suggestion produced by the last auto-build run.
    @State var autoBuildSuggestion: AutoBuildSuggestion?

    /// True while the Auto Build settings sheet is shown.
    @State var showAutoBuildSettings: Bool = false

    /// The settings of the build under review; saved to the document when the
    /// suggestion is applied.
    @State var autoBuildPreferences: AutoBuildPreferences?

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

    var spreads: [Spread] { document.project.spreads }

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
    var canvasContent: some View {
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
    var inspectorStack: some View {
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
}
