import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - ProjectWindow

/// The main editing window for a single SmartFoto document.
///
/// Uses a three-column `NavigationSplitView`:
/// - **Sidebar**  – `PhotoTrayView`: imported assets / import button
/// - **Content**  – `SpreadCanvasView`: the spread currently selected in the
///   inspector. Shows a "select a spread" placeholder when nothing is selected.
/// - **Detail**   – Stacked inspector:
///     - `SpreadListView` (spread navigator / page-count badge)
///     - `TemplateInspector` (layout template picker, only when a spread is open)
///     - `BookSetupInspector` (book size / cover / paper)
///
/// ### Selection model
/// `selectedSpreadIndex: Int?` is owned here and threaded as a `Binding` into
/// both `SpreadListView` (so clicking a row opens the canvas) and into
/// `SpreadCanvasView` / `TemplateInspector`. `selectedFrameID: UUID?` tracks
/// which `PhotoFrame` is active for pan/zoom gestures.
struct ProjectWindow: View {

    @Binding var document: SmartFotoDocument

    /// Shown on first open when the project has no spreads configured.
    @State private var showNewBookSheet: Bool

    /// Index (into `document.project.spreads`) of the spread shown in the canvas.
    @State private var selectedSpreadIndex: Int? = nil

    /// UUID of the frame that is currently selected for pan/zoom interaction.
    @State private var selectedFrameID: UUID? = nil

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
        NavigationSplitView {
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
            PreflightSheetView(issues: preflightIssues) {
                // "Export Anyway" — proceed despite issues.
                presentSavePanel()
            }
        }
        .sheet(isPresented: $showExportPreview) {
            if let url = exportedPDFURL {
                ExportPreviewView(pdfURL: url)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let msg = exportStatusMessage {
                Text(msg)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(NSColor.windowBackgroundColor).opacity(0.9))
            }
        }
    }

    // MARK: - Canvas

    @ViewBuilder
    private var canvasContent: some View {
        if let idx = selectedSpreadIndex, idx < spreads.count {
            SpreadCanvasView(
                document: $document,
                spreadIndex: idx,
                selectedFrameID: $selectedFrameID
            )
        } else {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("Select a spread in the inspector to start editing")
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

    @ViewBuilder
    private var inspectorStack: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: []) {
                // Spread navigator
                SpreadListView(
                    document: $document,
                    selectedSpreadIndex: $selectedSpreadIndex
                )
                .frame(minHeight: 220, maxHeight: 380)

                Divider()

                // Template picker — shown only when a spread is open
                if let idx = selectedSpreadIndex, idx < spreads.count {
                    TemplateInspector(
                        document: $document,
                        spreadIndex: idx
                    )
                    .frame(minHeight: 260)

                    Divider()
                }

                // Book-level settings
                BookSetupInspector(document: $document)
            }
        }
        .navigationTitle("Inspector")
    }

    // MARK: - Export Pipeline

    /// Step 1: Run preflight. If issues exist, show the sheet; otherwise go to save panel.
    private func beginExport() {
        let project = document.project
        let interiorSpreads = project.spreads.filter { !$0.isCover }
        let assetMap: [UUID: Asset] = Dictionary(
            uniqueKeysWithValues: project.assets.map { ($0.id, $0) }
        )

        let issues = ExportPreflight.run(
            project: project,
            interiorSpreads: interiorSpreads,
            assetMap: assetMap
        )

        // Only interrupt with the sheet for actionable issues (warnings/errors).
        // Info-only findings (e.g. the computed spine width) don't block export.
        let needsConfirmation = issues.contains { $0.severity == .warning || $0.severity == .error }
        if needsConfirmation {
            preflightIssues = issues
            showPreflightSheet = true
        } else {
            presentSavePanel()
        }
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
    /// Runs synchronously on the main thread; for large books this may block the UI
    /// briefly. TODO: move to async Task with progress reporting.
    private func performExport(to url: URL) {
        // Derive sibling URLs with -pages / -cover suffixes.
        let dir          = url.deletingLastPathComponent()
        let baseName     = url.deletingPathExtension().lastPathComponent
        let pagesURL     = dir.appendingPathComponent("\(baseName)-pages.pdf")
        let coverURL     = dir.appendingPathComponent("\(baseName)-cover.pdf")

        // --- Export interior pages ---
        do {
            try PDFExporter.export(document: document, to: pagesURL)
        } catch {
            setStatus("Interior export failed: \(error.localizedDescription)")
            let alert = NSAlert()
            alert.messageText     = "Interior Export Failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle      = .critical
            alert.runModal()
            return
        }

        // --- Export cover ---
        var coverExportNote = ""
        do {
            try PDFExporter.exportCover(document: document, to: coverURL)
            exportedCoverURL = coverURL
            coverExportNote = " Cover: \(coverURL.lastPathComponent)"
        } catch PDFExportError.noCoverSpread {
            // No cover spread is a non-fatal condition: report it in the status bar
            // but still show the interior PDF preview.
            coverExportNote = " (no cover spread — cover PDF skipped)"
        } catch {
            // Cover export failed for an unexpected reason — warn but don't block
            // the user from seeing the interior PDF.
            coverExportNote = " Cover export failed: \(error.localizedDescription)"
        }

        // Show the interior PDF in the preview sheet.
        exportedPDFURL = pagesURL
        showExportPreview = true
        setStatus("Exported \(pagesURL.lastPathComponent).\(coverExportNote)")
    }

    /// Shows a transient status message that disappears after 4 seconds.
    private func setStatus(_ message: String) {
        exportStatusMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            exportStatusMessage = nil
        }
    }
}
