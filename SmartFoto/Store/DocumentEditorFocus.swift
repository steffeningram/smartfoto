import SwiftUI

/// Focused-value key so app-level Edit-menu commands can target the
/// focused window's `DocumentEditor`.
struct DocumentEditorKey: FocusedValueKey {
    typealias Value = DocumentEditor
}

extension FocusedValues {
    var documentEditor: DocumentEditor? {
        get { self[DocumentEditorKey.self] }
        set { self[DocumentEditorKey.self] = newValue }
    }
}
