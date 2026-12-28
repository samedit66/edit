import AppKit
import LanguageServer

extension FormattingRequest {
  func requiresReview(_ result: String) -> Bool {
    guard let selection else { return false }
    let line = (source as NSString).lineRange(for: selection)
    let before = (source as NSString).substring(to: line.location)
    let after = (source as NSString).substring(from: NSMaxRange(line))
    return result.utf8.count < before.utf8.count + after.utf8.count
      || !result.utf8.starts(with: before.utf8)
      || !result.utf8.reversed().starts(with: after.utf8.reversed())
      || (!after.isEmpty && !result.utf8.dropLast(after.utf8.count).isEmpty
        && result.utf8.dropLast(after.utf8.count).last != 10)
  }
}

extension TextEditor {
  @objc func formatSelection() {
    refactor.run { model in try await model.formatDocument(selection: true) }
  }

  @objc func formatDocument() {
    refactor.run { model in try await model.formatDocument() }
  }
}

extension Workspace {
  func canFormat(selection: Bool = false) -> Bool {
    toolPermit != nil && canRefactor && (!selection || editor.selectedRange().length > 0)
      && formatter?.supports(selection: selection) == true
  }

  @discardableResult func formatDocument(selection: Bool = false) async throws -> Bool {
    let origin = document?.url
    await toolTask?.value
    guard origin == document?.url, let context = tools else { throw CancellationError() }
    refreshEditorConfig()
    guard let permit = toolPermit, canFormat(selection: selection), let provider = formatter,
      let file = document
    else {
      throw RefactorError("Formatter unavailable")
    }
    let id = UUID()
    formattingID = id
    formattingStatus = nil
    let progress = Task {
      try await Task.sleep(for: .milliseconds(200))
      if formattingID == id {
        formattingStatus = "Formatting with " + provider.name + " · Esc to cancel"
      }
    }
    defer {
      progress.cancel()
      if formattingID == id {
        formattingStatus = nil
        formattingID = nil
      }
    }
    let request = FormattingRequest(
      source: editor.string, file: file.url, project: root,
      selection: selection ? editor.selectedRange() : nil,
      options: indentation.options, maxLineLength: editorConfig.maxLineLength)
    let revision = languageService.revision
    let result: String
    switch provider {
    case .server:
      guard
        let edits = try await languageService.format(request.selection, options: request.options)
      else {
        try Task.checkCancellation()
        notice("\(provider.name) returned no changes")
        return false
      }
      result = try await Task.detached {
        guard let plan = TextEditPlan(edits, in: request.source) else {
          throw RefactorError(
            "The server returned invalid formatting changes. Nothing was applied. Check the server version."
          )
        }
        return plan.applying(to: request.source)
      }.value
    case .cli(let tool):
      result = try await request.run(
        tool, permit: permit, environment: tools?.environment ?? Executable.environment(),
        cwd: formatters?.custom.contains(tool) == true ? root : tools?.root)
    }
    let plan = await Task.detached { TextEditPlan.replacement(from: request.source, to: result) }
      .value
    try Task.checkCancellation()
    guard context == tools, permit === toolPermit, formattingID == id, provider == formatter,
      indentation.options == request.options,
      request.maxLineLength == editorConfig.maxLineLength,
      let current = document, current.url == request.file,
      request.source.utf8.elementsEqual(editor.string.utf8), revision == languageService.revision,
      canFormat(selection: selection), !selection || request.selection == editor.selectedRange()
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
    if request.requiresReview(result) {
      return try await review(batch, title: "Formatting affects other lines")
    }
    try await applyEdits(batch)
    return true
  }
}
