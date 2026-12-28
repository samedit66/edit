import AppKit
import LanguageServer

extension TextEditor {
  func hintAt(_ point: NSPoint) -> (InlayHints.Piece, NSRect)? {
    guard inlays.window != nil else { return nil }
    return inlays.boxes(self).first { $0.1.contains(point) }
  }
  func hoverHint(_ piece: InlayHints.Piece, rect: NSRect) {
    hideDiagnostic()
    diagnosticDelay = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
      guard let self, let service = self.workspace?.languageService else { return }
      let hint = (try? await service.resolveHint(piece.item.hint)) ?? piece.item.hint
      guard !Task.isCancelled, hint.parts.indices.contains(piece.part),
        self.visibleRect.intersects(rect)
      else { return }
      let part = hint.parts[piece.part]
      let full = HoverContent.code(hint.parts.map(\.value).joined())
      let content = piece.abbreviated ? full : part.tooltip ?? hint.tooltip ?? full
      self.presentHover(
        issue: nil, contents: [content], point: NSPoint(x: rect.midX, y: rect.midY), pinned: false
      )
      self.diagnosticTip?.sourceRect = rect
    }
  }
  func followHint(_ piece: InlayHints.Piece) {
    diagnosticDelay = Task { [weak self] in
      guard let self, let model = self.workspace else { return }
      let hint = (try? await model.languageService.resolveHint(piece.item.hint)) ?? piece.item.hint
      guard !Task.isCancelled, hint.parts.indices.contains(piece.part),
        let target = hint.parts[piece.part].location
      else { return }
      model.follow(target)
    }
  }
  func hintMenu(_ piece: InlayHints.Piece) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let hint = piece.item.hint
    func add(_ title: String, _ action: Selector) {
      let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      item.target = self
      item.representedObject = piece
      item.tag = workspace?.languageService.revision ?? -1
    }
    if !hint.edits.isEmpty || workspace?.languageService.capabilities.resolveInlayHint == true {
      add(hint.kind == 1 ? "Insert Type Annotation" : "Apply Hint", #selector(insertHint(_:)))
    }
    if hint.kind == 1 || hint.kind == 2 {
      add(hint.kind == 1 ? "Hide Type Hints" : "Hide Parameter Hints", #selector(hideHintKind(_:)))
    }
    add("Hide Inlay Hints", #selector(hideAllHints))
    return menu
  }
  @objc private func hideAllHints() { workspace?.languageService.setHint(.enabled, enabled: false) }
  @objc private func hideHintKind(_ sender: NSMenuItem) {
    guard let piece = sender.representedObject as? InlayHints.Piece else { return }
    workspace?.languageService.setHint(
      piece.item.hint.kind == 1 ? .types : .parameters, enabled: false)
  }
  @objc private func insertHint(_ sender: NSMenuItem) {
    guard let piece = sender.representedObject as? InlayHints.Piece else { return }
    let revision = sender.tag
    refactor.run { model in
      guard revision == model.languageService.revision else { return }
      try await model.applyHint(piece.item.hint)
    }
  }
}

extension Workspace {
  func applyHint(_ hint: InlayHint) async throws {
    let revision = languageService.revision
    let resolved = hint.edits.isEmpty ? try await languageService.resolveHint(hint) : hint
    guard !resolved.edits.isEmpty, let file = document,
      let plan = TextEditPlan(resolved.edits, in: editor.string)
    else { throw RefactorError("Server supplied no applicable edits") }
    let value = try file.replacingText(plan.applying(to: editor.string))
    let change = WorkspaceEdits.File(before: file, source: editor.string, after: value, plan: plan)
    try await applyEdits(
      WorkspaceEdits(
        root: root, files: [change], annotations: [], revision: revision, origin: file.url))
  }
}
