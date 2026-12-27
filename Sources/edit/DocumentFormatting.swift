import AppKit
import LanguageServer

extension TextEditor {
  @objc func formatDocument() {
    refactor.run { model in try await model.formatDocument() }
  }
}

extension Workspace {
  func canFormat() -> Bool {
    canRefactor && formatter?.supports(selection: false) == true
  }

  @discardableResult func formatDocument() async throws -> Bool {
    guard canFormat(), let provider = formatter, let file = document, let settings = formatters
    else {
      throw RefactorError("Formatter unavailable")
    }
    let request = FormattingRequest(
      source: editor.string, file: file.url, project: root, selection: nil,
      options: settings.options)
    let revision = languageService.revision
    let result: String
    switch provider {
    case .server:
      guard
        let edits = try await languageService.format(request.selection, options: request.options)
      else {
        throw RefactorError("\(provider.name) returned no formatting result")
      }
      result = try await Task.detached {
        guard let plan = TextEditPlan(edits, in: request.source) else {
          throw RefactorError("Invalid formatting edits")
        }
        return plan.applying(to: request.source)
      }.value
    case .cli: throw RefactorError("CLI formatting unavailable")
    }
    let plan = await Task.detached { TextEditPlan.replacement(from: request.source, to: result) }
      .value
    try Task.checkCancellation()
    guard provider == formatter, let current = document, current.url == request.file,
      request.source.utf8.elementsEqual(editor.string.utf8), revision == languageService.revision,
      canFormat()
    else { throw CancellationError() }
    guard !plan.changes.isEmpty else {
      notice("Already formatted")
      return false
    }
    let change = WorkspaceEdits.File(
      before: current, source: request.source, after: try current.replacingText(result), plan: plan)
    let batch = WorkspaceEdits(
      root: request.project, files: [change], annotations: [], revision: revision,
      origin: request.file)
    try await applyEdits(batch)
    return true
  }
}
