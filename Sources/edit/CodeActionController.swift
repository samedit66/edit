import AppKit
import LanguageServer

extension CodeAction {
  // These servers report suppressions as ordinary quickfix actions.
  var suppressesDiagnostic: Bool {
    let name = title.lowercased()
    return (name.hasPrefix("ignore ") && name.hasSuffix(" for this line"))
      || name.hasPrefix("add `# pyright: ignore")
      || (name.hasPrefix("ruff (") && name.hasSuffix("): disable for this line"))
  }
}

extension TextEditor {
  @objc func organizeImports() {
    requestActions(NSRange(location: 0, length: string.utf16.count), only: "source.organizeImports")
  }
  @objc func showCodeActions() { requestActions(selectedRange()) }
  @objc func contextActions(_ item: NSMenuItem) {
    let range = selectedRange()
    requestActions(
      NSLocationInRange(item.tag, range) ? range : NSRange(location: item.tag, length: 0))
  }
  func requestActions(_ range: NSRange, only: String? = nil, available: [CodeAction]? = nil) {
    guard let revision = workspace?.languageService.revision else { return }
    refactor.run { model in
      let service = model.languageService
      guard service.revision == revision else { return }
      let actions: [CodeAction]
      if let available {
        actions = available
      } else {
        actions = try await service.codeActions(range, only: only)
      }
      guard !actions.isEmpty else { throw RefactorError("No code actions here") }
      if only == "source.organizeImports", actions.count == 1, let action = actions.first,
        action.disabled == nil
      {
        let changes = try await service.actionEdit(action)
        try await model.review(changes, title: action.title)
        return
      }
      let editor = model.editor
      let menu = NSMenu()
      menu.autoenablesItems = false
      let selection = ActionSelection()
      for (i, action) in actions.enumerated() {
        let title = action.title + (action.disabled.map { " — " + $0 } ?? "")
        let item = menu.addItem(
          withTitle: title, action: #selector(ActionSelection.choose(_:)), keyEquivalent: "")
        item.target = selection
        item.tag = i
        item.isEnabled = action.disabled == nil
        if action.preferred {
          item.image = NSImage(systemSymbolName: "star.fill", accessibilityDescription: "Preferred")
        }
      }
      let p = editor.anchor(at: range.location)
      menu.popUp(positioning: nil, at: NSPoint(x: p.x, y: p.y + 12), in: editor)
      guard let i = selection.index, revision == service.revision else { return }
      try Task.checkCancellation()
      let edit = try await service.actionEdit(actions[i])
      try await model.review(edit, title: actions[i].title)
    }
  }
}

@MainActor private final class ActionSelection: NSObject {
  var index: Int?
  @objc func choose(_ sender: NSMenuItem) { index = sender.tag }
}
