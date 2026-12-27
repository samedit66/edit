import AppKit

extension TextEditor {
  @objc func renameSymbol() { refactor.begin(at: selectedRange().location) }
  @objc func contextRename(_ item: NSMenuItem) { refactor.begin(at: item.tag) }
}

@MainActor final class RenameController: NSObject, NSTextFieldDelegate {
  private weak var editor: TextEditor?
  private var task: Task<Void, Never>?
  private var prompt: NSPopover?
  private var original = ""
  private var offset = 0
  private var revision = 0
  var busy: Bool { task != nil || prompt?.isShown == true }
  init(_ editor: TextEditor) { self.editor = editor }

  func cancel() {
    task?.cancel()
    task = nil
    prompt?.close()
    prompt = nil
  }

  func run(_ action: @escaping @MainActor (Workspace) async throws -> Void) {
    cancel()
    guard let editor, let model = editor.workspace, model.canRefactor else { return }
    editor.cancelNavigation()
    editor.completions.dismiss()
    task = Task { [weak self] in
      defer { if !Task.isCancelled { self?.task = nil } }
      do {
        try Task.checkCancellation()
        try await action(model)
      } catch is CancellationError {} catch {
        if !Task.isCancelled {
          if error is CocoaError || error.localizedDescription.contains("Could not restore files") {
            model.show(error)
          } else {
            model.notice(error.localizedDescription)
          }
        }
      }
    }
  }

  func begin(at index: Int) {
    guard let editor else { return }
    let point = editor.symbolOffset(at: index)
    run { [weak self] model in
      let fallback = editor.word(at: point).map { (editor.string as NSString).substring(with: $0) }
      let prepared = try await model.languageService.prepareRename(at: point)
      guard let name = prepared ?? fallback, !name.isEmpty else {
        throw RefactorError("No symbol here")
      }
      self?.show(name, at: point, model: model)
    }
  }

  private func show(_ name: String, at point: Int, model: Workspace) {
    let editor = model.editor
    guard editor.window != nil else { return }
    offset = point
    original = name
    revision = model.languageService.revision
    let field = NSTextField(string: name)
    field.delegate = self
    field.font = editor.font
    field.placeholderString = "New name"
    field.setAccessibilityLabel("Rename Symbol")
    field.frame = NSRect(x: 10, y: 10, width: 270, height: 30)
    let controller = NSViewController()
    controller.view = NSView(frame: NSRect(x: 0, y: 0, width: 290, height: 50))
    controller.view.addSubview(field)
    let panel = NSPopover()
    panel.contentViewController = controller
    panel.behavior = .transient
    panel.animates = false
    prompt = panel
    let p = editor.anchor(at: point)
    panel.show(
      relativeTo: NSRect(x: p.x, y: p.y - 9, width: 1, height: 18), of: editor, preferredEdge: .maxY
    )
    field.window?.makeFirstResponder(field)
    field.selectText(nil)
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    let confirm = command == #selector(NSResponder.insertNewline(_:))
    guard confirm || command == #selector(NSResponder.cancelOperation(_:)) else { return false }
    let value = control.stringValue
    cancel()
    guard let editor else { return true }
    editor.window?.makeFirstResponder(editor)
    guard confirm, editor.workspace?.languageService.revision == revision,
      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value != original
    else { return true }
    run { [offset, original] model in
      let changes = try await model.languageService.rename(at: offset, to: value)
      try await model.review(changes, title: "Rename \(original) → \(value)")
    }
    return true
  }
}
