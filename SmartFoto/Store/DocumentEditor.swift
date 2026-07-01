import Foundation
import Combine

/// Owns the undo/redo history for a single document window. Reference type so it
/// can be shared through the environment and targeted by Edit-menu commands.
///
/// Snapshots capture `BookProject` *layout* (spreads/spec/title). On restore the
/// current `project.assets` is preserved, so undo/redo never drops imported
/// photos — import stays outside the undo model.
final class DocumentEditor: ObservableObject {

    static let historyLimit = 50

    private struct Snapshot { let project: BookProject; let name: String }

    @Published private var undoStack: [Snapshot] = []
    @Published private var redoStack: [Snapshot] = []

    private var get: (() -> BookProject)?
    private var set: ((BookProject) -> Void)?

    /// Connects the editor to the document's project accessors. Called from the
    /// hosting view on each body evaluation so the closures stay current.
    func bind(get: @escaping () -> BookProject, set: @escaping (BookProject) -> Void) {
        self.get = get
        self.set = set
    }

    /// Test/utility hook: write the project through the bound setter from inside a
    /// `perform`/`beginInteraction` block.
    func setForTest(_ project: BookProject) { set?(project) }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoActionName: String? { undoStack.last?.name }
    var redoActionName: String? { redoStack.last?.name }

    /// Runs a discrete edit: snapshots the project first, runs `mutate` (which
    /// writes the new project via the bound setter), then records the undo step.
    func perform(_ name: String, _ mutate: () -> Void) {
        guard let get else { mutate(); return }
        let before = get()
        mutate()
        push(before, name: name)
        redoStack.removeAll()
    }

    func undo() {
        guard let get, let set, let step = undoStack.popLast() else { return }
        redoStack.append(Snapshot(project: get(), name: step.name))
        set(restoreLayout(step.project, into: get()))
    }

    func redo() {
        guard let get, let set, let step = redoStack.popLast() else { return }
        undoStack.append(Snapshot(project: get(), name: step.name))
        set(restoreLayout(step.project, into: get()))
    }

    // MARK: - Private

    private func push(_ project: BookProject, name: String) {
        undoStack.append(Snapshot(project: project, name: name))
        if undoStack.count > Self.historyLimit { undoStack.removeFirst() }
    }

    /// Restores `snapshot`'s layout while keeping the *current* assets.
    private func restoreLayout(_ snapshot: BookProject, into current: BookProject) -> BookProject {
        var result = snapshot
        result.assets = current.assets
        return result
    }
}
