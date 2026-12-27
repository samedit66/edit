import AppKit
import LanguageServer

extension CompletionItem {
  static func matching(_ items: [Self], prefix: String) -> [Self] {
    let lower = prefix.lowercased()
    return items.enumerated().compactMap { i, item -> (Int, String, Int)? in
      let value = item.filterText ?? item.label
      let rank: Int
      if value == prefix {
        rank = 0
      } else if value.hasPrefix(prefix) {
        rank = 1
      } else if value.lowercased().hasPrefix(lower) {
        rank = 2
      } else {
        var rest = lower[...]
        for c in value.lowercased() where rest.first == c { rest.removeFirst() }
        guard rest.isEmpty else { return nil }
        rank = 3
      }
      return (rank, item.sortText ?? item.label, i)
    }.sorted(by: <).map { items[$0.2] }
  }
}

extension SignatureHelp.Signature {
  func parameterRange(_ index: Int) -> NSRange? {
    guard let parameters, parameters.indices.contains(index) else { return nil }
    let text = label as NSString
    var offset = text.range(of: "(").location
    offset = offset == NSNotFound ? 0 : offset + 1
    for i in 0...index {
      let range: NSRange
      switch parameters[i].label {
      case .offsets(let start, let end):
        guard start >= 0, end >= start, end <= text.length else { return nil }
        range = NSRange(location: start, length: end - start)
      case .text(let name):
        range = text.range(of: name, range: NSRange(location: offset, length: text.length - offset))
        guard range.location != NSNotFound else { return nil }
      }
      if i == index { return range }
      offset = NSMaxRange(range)
    }
    return nil
  }
}

@MainActor final class CompletionController {
  private unowned let editor: TextEditor
  private var service: LanguageService? { editor.workspace?.languageService }
  private var panel: CompletionPanel?
  private var request: Task<Void, Never>?
  private var resolve: Task<Void, Never>?
  private var cache: [Int: CompletionItem] = [:]
  private var selected = 0
  private var revision = 0
  private var prefix = NSRange()
  private var list: CompletionList?
  private var initialPrefix = ""
  private(set) var rows: [CompletionItem] = []
  private(set) var snippet: SnippetSession?
  private(set) var signatureHelp: SignatureHelp?
  private var signaturePending = false
  private var overload = 0
  private var confirming = false
  var active: Bool { request != nil || !rows.isEmpty || signatureHelp != nil }
  var input = false
  init(_ editor: TextEditor) { self.editor = editor }

  private func showPanel(prefix: String) {
    guard editor.window != nil else { return }
    if panel == nil {
      panel = CompletionPanel()
      panel?.accept = { [weak self] row in self?.accept(row) }
    }
    panel?.show(rows, prefix: prefix, selected: selected, editor: editor)
  }

  func dismiss(reset: Bool = false) {
    request?.cancel()
    request = nil
    resolve?.cancel()
    resolve = nil
    confirming = false
    cache.removeAll()
    list = nil
    rows = []
    signatureHelp = nil
    signaturePending = false
    if reset { snippet = nil }
    panel?.hide()
  }

  func selectionChanged() {
    guard !input else { return }
    if active
      && (NSMaxRange(prefix) != editor.selectedRange().location
        || (editor.selectedRange().length > 0 && snippet?.current != editor.selectedRange()))
    {
      dismiss()
    }
    if let field = snippet?.current {
      let r = editor.selectedRange()
      if r.location < field.location || NSMaxRange(r) > NSMaxRange(field) { snippet = nil }
    }
  }

  func edited(_ range: NSRange, length: Int) {
    if snippet?.update(range, length: length) == false { snippet = nil }
  }

  func typed(_ character: String, deleting: Bool = false) {
    guard let service, !editor.hasMarkedText(), editor.selectedRange().length == 0 else {
      dismiss()
      return
    }
    let signatures = service.signature
    if signatures?.triggerCharacters?.contains(character) == true
      || signatures?.retriggerCharacters?.contains(character) == true
    {
      signature()
      return
    }
    if service.completion?.triggerCharacters?.contains(character) == true {
      complete(trigger: character)
      return
    }
    let position = editor.selectedRange().location
    let word = service.completion != nil && position > 0 ? editor.word(at: position - 1) : nil
    if let word, position - word.location >= 2 || list != nil,
      !deleting || list != nil
    {
      complete(automatic: true)
    } else if (signatureHelp != nil || signaturePending) && character != ")" && character != "\n" {
      signature()
    } else {
      dismiss()
    }
  }

  func complete(trigger: String? = nil, automatic: Bool = false) {
    let cursor = editor.selectedRange()
    guard let service, let options = service.completion, editor.isEditable,
      cursor.length == 0, !editor.hasMarkedText()
    else {
      dismiss()
      return
    }
    let offset = cursor.location
    let start = offset > 0 ? editor.word(at: offset - 1)?.location ?? offset : offset
    let range = NSRange(location: start, length: offset - start)
    let value = (editor.string as NSString).substring(with: range)
    let previous = automatic && start == prefix.location ? list : nil
    let base = initialPrefix
    dismiss()
    editor.hideDiagnostic()
    prefix = range
    revision = service.revision
    // Only reuse items whose insertion does not depend on old document positions.
    if let previous, !previous.isIncomplete, value.hasPrefix(base), options.resolveProvider != true,
      previous.items.allSatisfy({ $0.textEdit == nil && $0.additionalTextEdits == nil })
    {
      present(previous, value: value)
      return
    }
    initialPrefix = value
    request = Task { [weak self] in
      defer { if !Task.isCancelled { self?.request = nil } }
      do {
        if automatic { try await Task.sleep(for: .milliseconds(100)) }
        let response = try await service.complete(
          at: offset, trigger: trigger, incomplete: previous?.isIncomplete == true)
        guard let self, !Task.isCancelled, self.valid else { return }
        self.present(response, value: value)
      } catch {
        if !Task.isCancelled && !automatic && trigger == nil {
          self?.editor.workspace?.notice("Completion unavailable")
        }
      }
    }
  }

  private var valid: Bool {
    service?.revision == revision
      && editor.selectedRange() == NSRange(location: NSMaxRange(prefix), length: 0)
      && !editor.hasMarkedText()
  }

  private func present(_ response: CompletionList, value: String) {
    rows = CompletionItem.matching(response.items, prefix: value).filter {
      $0.insertTextFormat != 2
        || Snippet($0.textEdit?.newText ?? $0.insertText ?? $0.label, enabled: true) != nil
    }
    guard !rows.isEmpty else { return }
    list = response
    selected = rows.firstIndex { $0.preselect == true } ?? 0
    showPanel(prefix: value)
    describe()
  }

  private func documentation(_ item: CompletionItem) {
    guard let panel else { return }
    var parts: [HoverContent] = []
    if let detail = item.detail { parts.append(.code(detail)) }
    if let doc = item.documentation { parts.append(doc) }
    panel.display(
      parts.isEmpty
        ? nil
        : DocumentationRenderer.render(message: nil, contents: parts, theme: editor.diagnosticTheme)
    )
  }

  private func describe() {
    resolve?.cancel()
    documentation(cache[selected] ?? rows[selected])
    guard cache[selected] == nil, service?.completion?.resolveProvider == true else { return }
    resolveItem(selected, commit: false)
  }

  private func resolveItem(_ index: Int, commit: Bool) {
    guard let service else { return }
    let item = rows[index]
    confirming = commit
    resolve = Task { [weak self] in
      do {
        if !commit { try await Task.sleep(for: .milliseconds(150)) }
        let result = try await service.resolve(item)
        guard let self, !Task.isCancelled, self.valid else { return }
        self.cache[index] = result
        if commit { self.insert(result) } else { self.documentation(result) }
      } catch {
        if commit && !Task.isCancelled {
          self?.dismiss()
          self?.editor.workspace?.notice("Completion unavailable")
        }
      }
    }
  }

  func accept(_ index: Int) {
    guard rows.indices.contains(index), valid else {
      dismiss()
      return
    }
    resolve?.cancel()
    if let result = cache[index] {
      insert(result)
    } else if service?.completion?.resolveProvider == true {
      resolveItem(index, commit: true)
    } else {
      insert(rows[index])
    }
  }

  private func insert(_ item: CompletionItem) {
    guard valid, let plan = CompletionEdits(item, in: editor.string, prefix: prefix) else {
      dismiss()
      editor.workspace?.notice("Cannot apply completion")
      return
    }
    dismiss()
    // Bulk changes bypass the single-range NSTextView delegate. Track an
    // ordinary completion inside a field, or start a fresh snippet.
    var outer = snippet
    if plan.changes.count != 1 || !plan.stops.isEmpty {
      outer = nil
    } else if let change = plan.changes.first,
      outer?.update(change.range, length: change.text.utf16.count) == false
    {
      outer = nil
    }
    input = true
    defer { input = false }
    guard editor.applyCompletion(plan) else { return }
    snippet = plan.stops.count > 1 ? SnippetSession(stops: plan.stops) : outer
    if snippet != nil || (item.textEdit?.newText ?? item.insertText)?.hasSuffix("(") == true {
      signature()
    }
  }

  func signature() {
    dismiss()
    guard let service, service.signature != nil, !editor.hasMarkedText() else { return }
    editor.hideDiagnostic()
    let cursor = editor.selectedRange()
    prefix = NSRange(location: cursor.location, length: 0)
    revision = service.revision
    signaturePending = true
    request = Task { [weak self] in
      defer {
        if !Task.isCancelled {
          self?.request = nil
          self?.signaturePending = false
        }
      }
      guard let result = try? await service.signature(at: cursor.location), !Task.isCancelled,
        let self, self.editor.selectedRange() == cursor, !result.signatures.isEmpty
      else { return }
      self.signatureHelp = result
      let i = result.activeSignature ?? 0
      self.overload = result.signatures.indices.contains(i) ? i : 0
      self.showPanel(prefix: "")
      self.renderSignature()
    }
  }

  private func renderSignature() {
    guard let result = signatureHelp else { return }
    let sig = result.signatures[overload]
    let theme = editor.diagnosticTheme
    let index = sig.activeParameter ?? result.activeParameter ?? 0
    let text = NSMutableAttributedString(
      string: sig.label,
      attributes: [.font: Typography.font(14), .foregroundColor: NSColor(theme.text)])
    if let range = sig.parameterRange(index) {
      text.addAttributes(
        [.foregroundColor: NSColor(theme.accent), .backgroundColor: NSColor(theme.selection)],
        range: range)
    }
    if result.signatures.count > 1 {
      text.append(
        NSAttributedString(
          string: "   \(overload+1)/\(result.signatures.count)  ↑↓",
          attributes: [.foregroundColor: NSColor(theme.muted)]))
    }
    var doc = sig.documentation
    if let params = sig.parameters, params.indices.contains(index) {
      doc = params[index].documentation ?? doc
    }
    if let doc {
      text.append(NSAttributedString(string: "\n\n"))
      text.append(DocumentationRenderer.render(message: nil, contents: [doc], theme: theme))
    }
    panel?.display(text)
  }

  func advance(backwards: Bool) -> Bool {
    guard var session = snippet else { return false }
    let next = session.index + (backwards ? -1 : 1)
    guard session.stops.indices.contains(next) else { return true }
    dismiss()
    session.index = next
    snippet = next == session.stops.count - 1 ? nil : session
    editor.setSelectedRange(session.current)
    editor.scrollRangeToVisible(session.current)
    if snippet != nil { signature() }
    return true
  }

  func handle(_ event: NSEvent) -> Bool {
    guard !editor.hasMarkedText(),
      event.modifierFlags.intersection([.command, .option, .control]).isEmpty
    else { return false }
    let key = event.keyCode
    if key == 53 && (active || snippet != nil) {
      dismiss(reset: true)
      return true
    }
    if !rows.isEmpty {
      switch key {
      case 36, 48, 76:
        if !confirming { accept(selected) }
        return true
      case 125, 126, 116, 121:
        let step = (key == 125 || key == 121 ? 1 : -1) * (key == 116 || key == 121 ? 10 : 1)
        selected = min(rows.count - 1, max(0, selected + step))
        confirming = false
        panel?.select(selected)
        describe()
        return true
      default: break
      }
    }
    if key == 48 { return advance(backwards: event.modifierFlags.contains(.shift)) }
    if let signatures = signatureHelp?.signatures, signatures.count > 1, key == 125 || key == 126 {
      overload = (overload + signatures.count + (key == 125 ? 1 : -1)) % signatures.count
      renderSignature()
      return true
    }
    return false
  }
}
