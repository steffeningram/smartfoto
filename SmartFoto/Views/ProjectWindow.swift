import SwiftUI

/// The main editing window for a single SmartFoto document.
///
/// Uses a three-column `NavigationSplitView`:
/// - **Sidebar** – `PhotoTrayView`: imported assets / import button
/// - **Content** – `SpreadListView`: all spreads in the book
/// - **Detail**  – `BookSetupInspector`: size, cover type, paper, page count
///
/// // TODO: M4 — replace `SpreadListView` content pane with `SpreadCanvasView`
///              for the currently selected spread
struct ProjectWindow: View {

    @Binding var document: SmartFotoDocument

    /// Shown when the project has no spreads yet (i.e. a brand-new document
    /// that the user hasn't configured).
    @State private var showNewBookSheet: Bool

    // MARK: - Init

    init(document: Binding<SmartFotoDocument>) {
        self._document = document
        // Show the sheet immediately if this document has no spreads
        _showNewBookSheet = State(initialValue: document.wrappedValue.project.spreads.isEmpty)
    }

    // MARK: - Body

    var body: some View {
        NavigationSplitView {
            PhotoTrayView(document: $document)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 300)
        } content: {
            SpreadListView(document: $document)
                .navigationSplitViewColumnWidth(min: 240, ideal: 300, max: 400)
        } detail: {
            BookSetupInspector(document: $document)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        }
        .navigationTitle(document.project.title)
        .sheet(isPresented: $showNewBookSheet) {
            NewBookSheet(document: $document, isPresented: $showNewBookSheet)
        }
    }
}
