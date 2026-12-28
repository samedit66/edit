import AppKit
import LanguageServer

extension CompletionItem {
  var compactDetail: String {
    guard
      let value = [labelDetails?.description, detail, labelDetails?.detail]
        .compactMap({ $0 }).first(where: { !$0.isEmpty && $0 != "..." && $0 != "…" })
    else { return "" }
    if value.hasPrefix("Overload[") { return "Overload" }
    for arrow in [" -> ", " → "] {
      if let range = value.range(of: arrow, options: .backwards) {
        return String(value[range.upperBound...].prefix { !$0.isNewline })
      }
    }
    return value.contains("(") || value.contains("\n") ? "" : value
  }

  static func matching(_ items: [Self], prefix: String) -> [Self] {
    return items.enumerated().compactMap { i, item -> (Int, String, Int)? in
      guard let rank = NameMatch(item.filterText ?? item.label, prefix)?.rank else { return nil }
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
  private(set) var selected = 0
  private var provisional = false
  private var resolving: Int?
  private var revision = 0
  private var prefix = NSRange()
  private var list: CompletionList?
  private var initialPrefix = ""
  private(set) var rows: [CompletionItem] = []
  private(set) var snippet: SnippetSession?
  private(set) var signatureHelp: SignatureHelp?
  private var signaturePanel: CompletionPanel?
  private var signatureRequest: Task<Void, Never>?
  private var signatureCursor = NSRange()
  private var selectedOverload: String?
  private var showingSignature: Bool { signatureHelp != nil || signatureRequest != nil }
  private(set) var overload = 0
  private var confirming = false
  var active: Bool { request != nil || !rows.isEmpty || showingSignature }
  var input = false
  init(_ editor: TextEditor) { self.editor = editor }

  func fitViewport() {
    panel?.fitViewport()
    signaturePanel?.fitViewport()
  }

  private func showPanel(prefix: String) {
    guard editor.window != nil else { return }
    if panel == nil {
      panel = CompletionPanel()
      panel?.accept = { [weak self] row in self?.accept(row) }
    }
    panel?.show(rows, prefix: prefix, selected: selected, editor: editor)
  }

  func dismiss(reset: Bool = false) {
    closeSignature()
    closeList()
    if reset { snippet = nil }
  }

  func closeSignature() {
    signatureRequest?.cancel()
    signatureRequest = nil
    selectedOverload = nil
    signatureHelp = nil
    signaturePanel?.hide()
    if !rows.isEmpty { panel?.reposition() }
  }

  private func cancelListRequests() {
    request?.cancel()
    request = nil
    resolve?.cancel()
    resolve = nil
    resolving = nil
    confirming = false
    cache.removeAll()
  }

  func closeList() {
    cancelListRequests()
    let wasVisible = list != nil
    list = nil
    provisional = false
    rows = []
    panel?.hide()
    if wasVisible { signaturePanel?.reposition() }
  }

  func selectionChanged() {
    guard !input else { return }
    let cursor = editor.selectedRange()
    if showingSignature && cursor != signatureCursor { closeSignature() }
    if (request != nil || !rows.isEmpty)
      && (NSMaxRange(prefix) != cursor.location || cursor.length > 0)
    {
      closeList()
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
    let trigger =
      signatures?.triggerCharacters?.contains(character) == true
      || signatures?.retriggerCharacters?.contains(character) == true
    if character == ")" || character == "(" || character == "\n" { closeSignature() }
    if (trigger && service.automaticSignatures) || showingSignature { signature() }
    if service.suggestions != .manual,
      service.completion?.triggerCharacters?.contains(character) == true
    {
      complete(trigger: character)
      return
    }
    let position = editor.selectedRange().location
    let word = service.completion != nil && position > 0 ? editor.word(at: position - 1) : nil
    if let word, position - word.location >= 2 || list != nil || request != nil,
      service.suggestions == .automatic || list != nil || request != nil,
      !showingSignature
        || !(editor.string as NSString).substring(with: word).allSatisfy(\.isNumber),
      !deleting || list != nil
    {
      complete(automatic: true)
    } else {
      closeList()
    }
  }

  func complete(trigger: String? = nil, automatic: Bool = false) {
    let cursor = editor.selectedRange()
    guard let service, let options = service.completion, editor.isEditable,
      cursor.length == 0, !editor.hasMarkedText()
    else {
      closeList()
      return
    }
    let offset = cursor.location
    let start = offset > 0 ? editor.word(at: offset - 1)?.location ?? offset : offset
    let range = NSRange(location: start, length: offset - start)
    let value = (editor.string as NSString).substring(with: range)
    let refining = automatic && start == prefix.location
    let previous = refining ? list : nil
    // Keep one request in flight as a word grows, even when typing outruns the server.
    let waiting = refining && request != nil && range.length > prefix.length
    if waiting {
      confirming = false
    } else if previous != nil {
      cancelListRequests()
    } else {
      closeList()
    }
    editor.hideDiagnostic()
    prefix = range
    revision = service.revision
    if let previous {
      // Only position-independent, complete lists can be committed without a refresh.
      let local =
        !provisional && !previous.isIncomplete && value.hasPrefix(initialPrefix)
        && options.resolveProvider != true
        && previous.items.allSatisfy { $0.textEdit == nil && $0.additionalTextEdits == nil }
      present(previous, value: value, provisional: !local)
      if local { return }
    }
    if request == nil {
      requestList(
        trigger: trigger, automatic: automatic, incomplete: previous?.isIncomplete == true)
    }
  }

  private func requestList(trigger: String?, automatic: Bool, incomplete: Bool) {
    guard let service else { return }
    request = Task { [weak self] in
      guard !Task.isCancelled, let prefix = self?.prefix, let version = self?.revision else {
        return
      }
      let response = try? await service.complete(
        at: NSMaxRange(prefix), trigger: trigger, incomplete: incomplete)
      guard let self, !Task.isCancelled else { return }
      self.request = nil
      guard self.valid else {
        self.closeList()
        return
      }
      let value = (self.editor.string as NSString).substring(with: self.prefix)
      if version != self.revision {
        // A shorter prefix can seed the UI, never resolve or insert its old edits.
        if self.rows.isEmpty, let response {
          self.present(response, value: value, provisional: true)
        }
        self.requestList(trigger: nil, automatic: true, incomplete: response?.isIncomplete == true)
      } else if let response {
        self.initialPrefix = value
        self.present(response, value: value)
      } else {
        self.closeList()
        if !automatic && trigger == nil { self.editor.workspace?.notice("Completion unavailable") }
      }
    }
  }

  private var valid: Bool {
    service?.revision == revision
      && editor.selectedRange() == NSRange(location: NSMaxRange(prefix), length: 0)
      && !editor.hasMarkedText()
  }

  private func present(_ response: CompletionList, value: String, provisional: Bool = false) {
    let preferred = rows.indices.contains(selected) ? rows[selected] : nil
    let opening = rows.isEmpty
    self.provisional = provisional
    rows = CompletionItem.matching(response.items, prefix: value).filter {
      $0.insertTextFormat != 2
        || Snippet($0.textEdit?.newText ?? $0.insertText ?? $0.label, enabled: true) != nil
    }
    guard !rows.isEmpty else {
      closeList()
      return
    }
    list = response
    let retained = preferred.flatMap { old in
      rows.firstIndex {
        $0.label == old.label && $0.kind == old.kind && $0.sortText == old.sortText
          && $0.labelDetails?.description == old.labelDetails?.description
      }
    }
    let commit = confirming
    confirming = false
    selected = retained ?? rows.firstIndex { $0.preselect == true } ?? 0
    if opening { signaturePanel?.reposition() }
    showPanel(prefix: value)
    if commit, retained != nil {
      accept(selected)
    } else {
      describe()
    }
  }

  private func documentation(_ item: CompletionItem) {
    guard let panel else { return }
    var parts: [HoverContent] = []
    if let detail = item.detail ?? item.labelDetails?.detail ?? item.labelDetails?.description {
      let signature =
        detail.hasPrefix("Overload[")
        ? detail.replacingOccurrences(of: ", (", with: ",\n\n(") : detail
      parts.append(.code(signature))
    }
    if let doc = item.documentation { parts.append(doc) }
    panel.display(
      parts.isEmpty
        ? nil
        : DocumentationRenderer.render(message: nil, contents: parts, theme: editor.diagnosticTheme)
    )
  }

  private func describe() {
    resolve?.cancel()
    resolving = nil
    documentation(cache[selected] ?? rows[selected])
    guard rows.indices.contains(selected), !provisional, cache[selected] == nil,
      service?.completion?.resolveProvider == true
    else { return }
    resolveItem(selected, commit: false)
  }

  private func resolveItem(_ index: Int, commit: Bool) {
    guard let service else { return }
    let item = rows[index]
    confirming = commit
    resolve = Task { [weak self] in
      do {
        if !commit { try await Task.sleep(for: .milliseconds(150)) }
        try Task.checkCancellation()
        self?.resolving = index
        let result = try await service.resolve(item)
        guard let self, !Task.isCancelled, self.valid else { return }
        self.resolving = nil
        self.cache[index] = result
        if self.confirming { self.insert(result) } else { self.documentation(result) }
      } catch {
        guard !Task.isCancelled else { return }
        self?.resolving = nil
        if self?.confirming == true {
          self?.closeList()
          self?.editor.workspace?.notice("Completion unavailable")
        }
      }
    }
  }

  func accept(_ index: Int) {
    guard rows.indices.contains(index), valid else {
      closeList()
      return
    }
    // A provisional row can be navigated, but only its fresh counterpart may edit text.
    if provisional {
      selected = index
      panel?.select(index)
      confirming = true
      return
    }
    if resolving == index {
      confirming = true
      return
    }
    resolve?.cancel()
    resolving = nil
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
      closeList()
      editor.workspace?.notice("Cannot apply completion")
      return
    }
    let inCall = showingSignature
    closeList()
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
    if inCall || snippet != nil
      || (item.textEdit?.newText ?? item.insertText)?.hasSuffix("(") == true
    {
      signature()
    }
  }

  func signature() {
    guard let service, service.signature != nil, !editor.hasMarkedText() else {
      closeSignature()
      return
    }
    signatureRequest?.cancel()
    editor.hideDiagnostic()
    let cursor = editor.selectedRange()
    signatureCursor = cursor
    signaturePanel?.reposition()
    signatureRequest = Task { [weak self] in
      let result = try? await service.signature(at: cursor.location)
      guard !Task.isCancelled, let self else { return }
      self.signatureRequest = nil
      guard self.editor.selectedRange() == cursor, let result, !result.signatures.isEmpty else {
        self.closeSignature()
        return
      }
      let opening = self.signatureHelp == nil
      self.signatureHelp = result
      let i = result.activeSignature ?? 0
      if let label = self.selectedOverload,
        let match = result.signatures.firstIndex(where: { $0.label == label })
      {
        self.overload = match
      } else {
        self.selectedOverload = nil
        self.overload = result.signatures.indices.contains(i) ? i : 0
      }
      guard self.editor.window != nil else { return }
      if self.signaturePanel == nil { self.signaturePanel = CompletionPanel() }
      self.signaturePanel?.show([], prefix: "", selected: 0, editor: self.editor)
      if opening { self.panel?.reposition() }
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
    signaturePanel?.display(text)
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
    if event.modifierFlags.contains(.shift), key == 116 || key == 121,
      panel?.pageHelp(up: key == 116) == true || signaturePanel?.pageHelp(up: key == 116) == true
    {
      return true
    }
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
      selectedOverload = signatures[overload].label
      renderSignature()
      return true
    }
    return false
  }
}
