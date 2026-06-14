import SwiftUI

// MARK: - ProjectWindow

/// The main editing window for a single SmartFoto document.
///
/// Uses a three-column `NavigationSplitView`:
/// - **Sidebar** – `PhotoTrayView`: imported assets / import button
/// - **Content** – `SpreadCanvasView`: the spread currently selected in the spread
///   list (toggled via toolbar). When no spread is selected a prompt is shown.
/// - **Detail**  – Right-side inspector stack:
///     - `SpreadListView` (spread navigator / page count badge)
///     - `TemplateInspector` (template picker for the active page)
///     - `BookSetupInspector` (book size / cover / paper / page count)
///
/// ### Selection model
/// - `selectedSpreadIndex: Int?` — which spread drives the canvas.
/// - `selectedFrameID: UUID?` — which frame within that spread is currently
///   active for pan/zoom gestures (passed as a binding into `SpreadCanvasView`).
struct ProjectWindow: View {

    @Binding var document: SmartFotoDocument

    /// Shown on first open when the project has no spreads.
    @State private var showNewBookSheet: Bool

    /// Index of the spread currently shown in the canvas.
    /// `nil` when nothing is selected (shows the "select a spread" placeholder).
    @State private var selectedSpreadIndex: Int? = nil

    /// The UUID of the frame currently selected for pan/zoom interaction.
    @State private var selectedFrameID: UUID? = nil

    // MARK: - Init

    init(document: Binding<SmartFotoDocument>) {
        self._document = document
        _showNewBookSheet = State(
            initialValue: document.wrappedValue.project.spreads.isEmpty
        )
    }

    // MARK: - Derived

    private var spreads: [Spread] { document.project.spreads }

    // MARK: - Body

    var body: some View {
        NavigationSplitView {
            // Sidebar: photo tray
            PhotoTrayView(document: $document)
                .navigationSplitViewColumnWidth(min: 160, ideal: 200, max: 260)
        } content: {
            // Centre: spread canvas (or placeholder)
            canvasContent
                .navigationSplitViewColumnWidth(min: 400, ideal: 700)
        } detail: {
            // Detail: stacked inspectors
            inspectorStack
                .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 340)
        }
        .navigationTitle(document.project.title)
        .sheet(isPresented: $showNewBookSheet) {
            NewBookSheet(document: $document, isPresented: $showNewBookSheet)
        }
    }

    // MARK: - Canvas content

    @ViewBuilder
    private var canvasContent: some View {
        if let idx = selectedSpreadIndex, idx < spreads.count {
            SpreadCanvasView(
                document: $document,
                spreadIndex: idx,
                selectedFrameID: $selectedFrameID
            )
        } else {
            // Placeholder — no spread selected yet
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                Text("Select a spread in the inspector to start editing")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Inspector stack

    @ViewBuilder
    private var inspectorStack: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Spread navigator
                SpreadListView(
                    document: $document,
                    selectedSpreadIndex: $selectedSpreadIndex
                )
                .frame(minHeight: 240, maxHeight: 400)

                Divider()

                // Template picker (only when a spread is open)
                if let idx = selectedSpreadIndex, idx < spreads.count {
                    TemplateInspector(
                        document: $document,
                        spreadIndex: idx
                    )
                    .frame(minHeight: 280)

                    Divider()
                }

                // Book-level setup
                BookSetupInspector(document: $document)
            }
        }
        .navigationTitle("Inspector")
    }
}
