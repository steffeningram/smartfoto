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

    /// URL of the last successfully exported PDF.
    @State private var exportedPDFURL: URL? = nil

    /// One-line status message shown below the toolbar (cleared after 4 s).
    @State private var exportStatusMessage: String? = nil

    // MARK: - Init

    init(document: Binding<SmartFotoDocument>) {
        self._document = document
        // Show NewBookSheet for brand-new documents that haven't been configured:
        // they will have the default title "Untitled Book" and no assets yet.
        let project = document.wrappedValue.project
        _showNewBookSheet = State(
            initialValue: project.assets.isEmpty && project.title == "Untitled Book"
        )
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

        if issues.isEmpty {
            presentSavePanel()
        } else {
            preflightIssues = issues
            showPreflightSheet = true
        }
    }

    /// Step 2: Present NSSavePanel so the user picks a destination URL.
    private func presentSavePanel() {
        let panel = NSSavePanel()
        panel.title                 = "Export PDF/X-3"
        panel.nameFieldStringValue  = "\(document.project.title).pdf"
        panel.allowedContentTypes   = [.pdf]
        panel.canCreateDirectories  = true

        guard panel.runModal() == .OK, let url = panel.url else { return }

        performExport(to: url)
    }

    /// Step 3: Run the exporter.
    ///
    /// v1 runs synchronously on the main thread. For large books this will
    /// block the UI briefly; a future iteration should dispatch to a
    /// background Task and show a progress indicator.
    /// TODO: M6 — move to async Task with progress reporting.
    private func performExport(to url: URL) {
        do {
            try PDFExporter.export(document: document, to: url)
            exportedPDFURL = url
            showExportPreview = true
            setStatus("Exported to \(url.lastPathComponent)")
        } catch {
            setStatus("Export failed: \(error.localizedDescription)")
            // Surface error in an alert.
            let alert = NSAlert()
            alert.messageText     = "Export Failed"
            alert.informativeText = error.localizedDescription
            alert.alertStyle      = .critical
            alert.runModal()
        }
    }

    /// Shows a transient status message that disappears after 4 seconds.
    private func setStatus(_ message: String) {
        exportStatusMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            exportStatusMessage = nil
        }
    }
}
