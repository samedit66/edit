import AppKit

struct WorkspaceEditHistory {
  let batch: WorkspaceEdits
  var undone = false

  func operation() throws -> WorkspaceEdits {
    let files = try batch.files.map { file in
      // An unsaved draft is the user's baseline, even if it wasn't on disk.
      let original =
        file.source.utf8.elementsEqual(file.before.text.utf8)
        ? file.before : try file.before.replacingText(file.source)
      if undone {
        return WorkspaceEdits.File(
          before: original, source: file.source, after: file.after, plan: file.plan)
      }
      var delta = 0
      let source = file.source as NSString
      let inverse = file.plan.changes.map { change in
        let span = NSRange(location: change.range.location + delta, length: change.text.utf16.count)
        delta += span.length - change.range.length
        return TextEditPlan.Change(range: span, text: source.substring(with: change.range))
      }
      guard let plan = TextEditPlan(changes: inverse, in: file.after.text) else {
        throw EditError.conflict
      }
      return WorkspaceEdits.File(
        before: file.after, source: file.after.text, after: original, plan: plan)
    }
    return WorkspaceEdits(
      root: batch.root, files: files, annotations: [], revision: batch.revision,
      origin: batch.origin)
  }
}

extension Workspace {
  func replayProjectEdit() async throws {
    guard var history = projectHistory, canRefactor, history.batch.root == root else {
      throw EditError.conflict
    }
    let operation = try history.operation()
    for file in operation.files
    where file.url.standardizedFileURL == document?.url.standardizedFileURL {
      guard editor.string.utf8.elementsEqual(file.source.utf8) else {
        throw RefactorError("Unsaved changes in \(file.url.lastPathComponent)")
      }
    }
    try await commitProjectEdits(operation)
    history.undone.toggle()
    projectHistory = history
  }
  @objc func undoProjectEdit() { performHistory(redo: false) }
  @objc func redoProjectEdit() { performHistory(redo: true) }
  private func performHistory(redo: Bool) {
    guard projectHistory?.undone == redo else { return }
    Task { do { try await replayProjectEdit() } catch { show(error) } }
  }
}
