import SwiftUI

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
///
/// // TODO: M5 — Add toolbar export button wired to PDF/X export pipeline
struct ProjectWindow: View {

    @Binding var document: SmartFotoDocument

    /// Shown on first open when the project has no spreads configured.
    @State private var showNewBookSheet: Bool

    /// Index (into `document.project.spreads`) of the spread shown in the canvas.
    @State private var selectedSpreadIndex: Int? = nil

    /// UUID of the frame that is currently selected for pan/zoom interaction.
    @State private var selectedFrameID: UUID? = nil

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
        .sheet(isPresented: $showNewBookSheet) {
            NewBookSheet(document: $document, isPresented: $showNewBookSheet)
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
}
