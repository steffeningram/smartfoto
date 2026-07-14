import XCTest
@testable import SmartFoto

final class DocumentEditorTests: XCTestCase {

    /// Backs a DocumentEditor with an in-memory project (no SwiftUI needed).
    private func makeEditor(_ project: BookProject) -> (DocumentEditor, () -> BookProject) {
        var storage = project
        let editor = DocumentEditor()
        editor.bind(get: { storage }, set: { storage = $0 })
        return (editor, { storage })
    }

    private func projectWithSpreads(_ n: Int) -> BookProject {
        BookProject(title: "T", spec: BookSpec(),
                    spreads: (0..<n).map { _ in Spread.makeBlank() },
                    assets: [], schemaVersion: 1)
    }

    func test_perform_thenUndo_restoresPriorLayout() {
        let (editor, read) = makeEditor(projectWithSpreads(2))
        XCTAssertFalse(editor.canUndo)

        editor.perform("Add Spread") {
            var p = read(); p.spreads.append(Spread.makeBlank())
            editor.setForTest(p)
        }
        XCTAssertEqual(read().spreads.count, 3)
        XCTAssertTrue(editor.canUndo)
        XCTAssertEqual(editor.undoActionName, "Add Spread")

        editor.undo()
        XCTAssertEqual(read().spreads.count, 2)
        XCTAssertTrue(editor.canRedo)
        XCTAssertEqual(editor.redoActionName, "Add Spread")
    }

    func test_redo_reappliesChange() {
        let (editor, read) = makeEditor(projectWithSpreads(2))
        editor.perform("Add Spread") {
            var p = read(); p.spreads.append(Spread.makeBlank()); editor.setForTest(p)
        }
        editor.undo()
        editor.redo()
        XCTAssertEqual(read().spreads.count, 3)
        XCTAssertFalse(editor.canRedo)
    }

    func test_newEditAfterUndo_clearsRedoStack() {
        let (editor, read) = makeEditor(projectWithSpreads(2))
        editor.perform("A") { var p = read(); p.spreads.append(Spread.makeBlank()); editor.setForTest(p) }
        editor.undo()
        XCTAssertTrue(editor.canRedo)
        editor.perform("B") { var p = read(); p.spreads.append(Spread.makeBlank()); editor.setForTest(p) }
        XCTAssertFalse(editor.canRedo)
    }

    func test_undo_preservesAssetsImportedAfterSnapshot() {
        let (editor, read) = makeEditor(projectWithSpreads(2))
        editor.perform("Edit") { var p = read(); p.spreads.append(Spread.makeBlank()); editor.setForTest(p) }
        // Simulate an import happening AFTER the edit (outside undo).
        var afterImport = read()
        afterImport.assets = [Asset(originalFileName: "x.jpg", relativePath: "x", thumbnailRelativePath: "xt", pixelWidth: 100, pixelHeight: 100)]
        editor.setForTest(afterImport)

        editor.undo()   // undoes the spread edit
        XCTAssertEqual(read().spreads.count, 2)          // layout rolled back
        XCTAssertEqual(read().assets.count, 1)           // imported asset NOT dropped
    }

    func test_historyIsCappedAtLimit() {
        let (editor, read) = makeEditor(projectWithSpreads(1))
        for i in 0..<(DocumentEditor.historyLimit + 10) {
            editor.perform("edit \(i)") { var p = read(); p.title = "\(i)"; editor.setForTest(p) }
        }
        var undos = 0
        while editor.canUndo { editor.undo(); undos += 1 }
        XCTAssertEqual(undos, DocumentEditor.historyLimit)
    }
}

extension DocumentEditorTests {

    func test_interaction_collapsesManyMutationsToOneUndoStep() {
        let (editor, read) = makeEditor(projectWithSpreads(1))
        editor.beginInteraction("Zoom Photo")
        for i in 0..<5 {
            var p = read(); p.title = "step\(i)"; editor.setForTest(p)
        }
        editor.endInteraction()

        XCTAssertTrue(editor.canUndo)
        XCTAssertEqual(editor.undoActionName, "Zoom Photo")
        editor.undo()
        XCTAssertEqual(read().title, "T")            // one step back to the start
        XCTAssertFalse(editor.canUndo)               // exactly one step was recorded
    }

    func test_interaction_withNoChange_recordsNothing() {
        let (editor, _) = makeEditor(projectWithSpreads(1))
        editor.beginInteraction("Zoom Photo")
        editor.endInteraction()          // no mutation between begin/end
        XCTAssertFalse(editor.canUndo)
    }

    func test_interaction_clearsRedoStackOnCommit() {
        let (editor, read) = makeEditor(projectWithSpreads(1))
        editor.perform("A") { var p = read(); p.title = "A"; editor.setForTest(p) }
        editor.undo()
        XCTAssertTrue(editor.canRedo)
        editor.beginInteraction("Move Photo")
        var p = read(); p.title = "B"; editor.setForTest(p)
        editor.endInteraction()
        XCTAssertFalse(editor.canRedo)
    }

    func test_performDuringOpenInteraction_flushesInteractionAsSeparateStep() {
        let (editor, read) = makeEditor(projectWithSpreads(1))
        editor.beginInteraction("Zoom Photo")
        var p = read(); p.title = "zoomed"; editor.setForTest(p)   // interaction changed the project
        // A discrete edit fires before the interaction was ended:
        editor.perform("Reset Crop") { var q = read(); q.title = "reset"; editor.setForTest(q) }
        // The interaction must have been committed as its OWN step, then the perform step.
        XCTAssertEqual(editor.undoActionName, "Reset Crop")
        editor.undo()
        XCTAssertEqual(read().title, "zoomed")            // reset rolled back to the zoomed state
        XCTAssertEqual(editor.undoActionName, "Zoom Photo")
        editor.undo()
        XCTAssertEqual(read().title, "T")                 // zoom rolled back to the original
    }

    func test_assetOnlyChange_recordsNoUndoStep() {
        let (editor, read) = makeEditor(projectWithSpreads(1))
        editor.perform("Import") {
            var p = read()
            p.assets = [Asset(originalFileName: "x.jpg", relativePath: "x",
                              thumbnailRelativePath: "xt", pixelWidth: 100, pixelHeight: 100)]
            editor.setForTest(p)
        }
        XCTAssertFalse(editor.canUndo)   // assets live outside the undo model
    }
}
