import SwiftUI

@main
struct SmartFotoApp: App {

    var body: some Scene {
        DocumentGroup(newDocument: SmartFotoDocument()) { file in
            ProjectWindow(document: file.$document)
        }
        .commands {
            CommandGroup(replacing: .undoRedo) {
                UndoRedoMenu()
            }
        }
    }
}

/// Edit-menu Undo/Redo commands bound to the focused window's `DocumentEditor`.
private struct UndoRedoMenu: View {
    @FocusedValue(\.documentEditor) private var editor

    var body: some View {
        Button(editor?.undoActionName.map { "Undo \($0)" } ?? "Undo") {
            editor?.undo()
        }
        .keyboardShortcut("z", modifiers: .command)
        .disabled(editor?.canUndo != true)

        Button(editor?.redoActionName.map { "Redo \($0)" } ?? "Redo") {
            editor?.redo()
        }
        .keyboardShortcut("z", modifiers: [.command, .shift])
        .disabled(editor?.canRedo != true)
    }
}
