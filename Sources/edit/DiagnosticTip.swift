import AppKit
import LanguageServer

/// The controls stay outside the scrolling text. A late hover response only enables
/// the documentation button, so it cannot move Quick Fix out from under the pointer.
final class DiagnosticTip: NSView {
  let scroll = NSScrollView()
  let body = NSTextView()
  private let divider = NSBox()
  private let copyButton = NSButton()
  private let pinButton = NSButton()
  private let docsButton = NSButton()
  private var fixButton: NSButton?
  private(set) var fixRequest: Task<Void, Never>?
  private var fixes: [CodeAction] = []
  private var message: NSAttributedString?
  private var documentation = NSAttributedString()
  private var savedOffset = NSPoint.zero
  private var showingDocs = false
  private var anchor = NSPoint.zero
  private weak var editor: TextEditor?
  private(set) var pinned = false
  var sourceRect = NSRect.zero
  var stringValue: String { body.string }
  override var isFlipped: Bool { true }

  func contains(_ point: NSPoint) -> Bool {
    if frame.contains(point) || sourceRect.contains(point) { return true }
    let below = anchor.y < frame.minY
    let edge = below ? frame.minY : frame.maxY
    let left = sourceRect.isEmpty ? anchor.x : sourceRect.minX
    let right = sourceRect.isEmpty ? anchor.x : sourceRect.maxX
    func bridges(from y: CGFloat) -> Bool {
      guard y != edge else { return false }
      let fraction = (point.y - y) / (edge - y)
      return (0...1).contains(fraction)
        && point.x >= left + (frame.minX - left) * fraction - 4
        && point.x <= right + (frame.maxX - right) * fraction + 4
    }
    if bridges(from: anchor.y) { return true }
    // The pointer can leave either end of the word after the popup has opened.
    let exit = below ? sourceRect.maxY : sourceRect.minY
    return !sourceRect.isEmpty && (below ? exit < edge : exit > edge) && bridges(from: exit)
  }

  func configure(
    editor: TextEditor, issue: Diagnostic?, documentation: NSAttributedString,
    anchor: NSPoint, fixAt offset: Int?, pinned: Bool
  ) {
    self.editor = editor
    self.anchor = anchor
    self.pinned = pinned
    let theme = editor.diagnosticTheme
    message = issue.map { DocumentationRenderer.diagnostic($0.problem, theme: theme) }
    wantsLayer = true
    layer?.cornerRadius = 9
    layer?.masksToBounds = true
    layer?.borderWidth = 1
    layer?.borderColor = NSColor(theme.muted).withAlphaComponent(0.55).cgColor
    layer?.backgroundColor = NSColor(theme.result).cgColor
    scroll.hasVerticalScroller = true
    scroll.scrollerStyle = .legacy
    scroll.autohidesScrollers = true
    scroll.drawsBackground = false
    body.isEditable = false
    body.isSelectable = true
    body.isVerticallyResizable = true
    body.isHorizontallyResizable = false
    body.drawsBackground = false
    body.textContainerInset = NSSize(width: 8, height: 9)
    body.textContainer?.widthTracksTextView = true
    body.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    scroll.documentView = body
    addSubview(scroll)
    divider.boxType = .separator
    addSubview(divider)
    if let offset {
      let button = NSButton(title: "", target: self, action: #selector(quickFix(_:)))
      button.isHidden = true
      button.tag = offset
      button.bezelStyle = .rounded
      button.bezelColor = NSColor(theme.selection)
      addSubview(button)
      fixButton = button
    }
    for button in [copyButton, pinButton, docsButton] {
      button.isBordered = false
      button.target = self
      button.contentTintColor = NSColor(theme.text)
      addSubview(button)
    }
    copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy")
    copyButton.toolTip = "Copy"
    copyButton.action = #selector(copyText)
    pinButton.action = #selector(pinOrClose)
    updatePin()
    docsButton.title = "Documentation"
    docsButton.toolTip = "Switch between diagnostic and documentation (⌥⌘K)"
    docsButton.action = #selector(toggleDocumentation)
    setDocumentation(documentation)
    display(message ?? documentation, offset: .zero)
  }

  func updateQuickFixes(_ issue: Diagnostic?) {
    guard let button = fixButton else { return }
    fixRequest?.cancel()
    fixes = []
    button.isHidden = true
    guard let issue, !issue.problem.provisional, let model = editor?.workspace, model.canRefactor
    else { return }
    let service = model.languageService
    fixRequest = Task { [weak self] in
      guard !Task.isCancelled,
        let actions = try? await service.codeActions(issue.range, only: "quickfix"),
        !Task.isCancelled, let self, self.editor?.diagnosticTip === self
      else { return }
      self.fixes = actions.filter { $0.disabled == nil }
      guard !self.fixes.isEmpty else { return }
      button.title = self.fixes.allSatisfy(\.suppressesDiagnostic) ? "Ignore…" : "Quick Fix…"
      button.isHidden = false
    }
  }

  @objc private func quickFix(_ button: NSButton) {
    guard let editor, editor.diagnosticTip === self, !fixes.isEmpty,
      let issue = editor.diagnostic(at: button.tag), !issue.problem.provisional
    else { return }
    window?.makeFirstResponder(editor)
    editor.requestActions(issue.range, only: "quickfix", available: fixes)
  }

  func setDocumentation(_ value: NSAttributedString) {
    documentation = value
    docsButton.isHidden = message == nil || value.length == 0
  }

  var canToggleDocumentation: Bool { !docsButton.isHidden }

  @objc func toggleDocumentation() {
    guard let message, canToggleDocumentation else { return }
    if !showingDocs { savedOffset = scroll.contentView.bounds.origin }
    pinned = true
    updatePin()
    showingDocs.toggle()
    docsButton.title = showingDocs ? "Diagnostic" : "Documentation"
    display(showingDocs ? documentation : message, offset: showingDocs ? .zero : savedOffset)
  }

  @objc private func copyText() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(body.string, forType: .string)
  }

  private func updatePin() {
    let title = pinned ? "Close (Esc)" : "Pin"
    pinButton.image = NSImage(
      systemSymbolName: pinned ? "xmark" : "pin", accessibilityDescription: title)
    pinButton.toolTip = title
  }

  @objc private func pinOrClose() {
    if pinned {
      editor?.hideDiagnostic()
    } else {
      pinned = true
      updatePin()
    }
  }

  func page(up: Bool) {
    scroll.pageDocumentation(up: up)
  }

  func fitViewport() {
    guard let editor, !editor.visibleRect.contains(frame) else { return }
    guard editor.visibleRect.contains(anchor) else {
      editor.hideDiagnostic()
      return
    }
    display(
      showingDocs ? documentation : message ?? documentation,
      offset: scroll.contentView.bounds.origin)
    if frame.isEmpty { editor.hideDiagnostic() }
  }

  private func display(_ text: NSAttributedString, offset: NSPoint) {
    guard let editor else { return }
    let visible = editor.visibleRect.insetBy(dx: 6, dy: 6)
    let width = min(
      visible.width, 520, max(message == nil ? 210 : 330, ceil(text.size().width) + 42))
    let gap: CGFloat = 18
    let below = visible.maxY - anchor.y - gap
    let above = anchor.y - visible.minY - gap
    let footer: CGFloat = 36
    let limit = min(pinned ? 560 : 420, visible.height * (pinned ? 0.7 : 0.55), max(below, above))
    guard width >= (fixButton == nil ? 190 : 300), limit > footer + 16 else {
      frame = .zero
      return
    }
    let height = min(
      limit,
      footer + 20
        + ceil(
          text.boundingRect(
            with: NSSize(width: width - 28, height: 100000),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
          ).height))
    let x = max(visible.minX, min(anchor.x - 10, visible.maxX - width))
    let y = below >= height ? anchor.y + gap : anchor.y - gap - height
    frame = NSRect(x: x, y: y, width: width, height: height)
    let bottom = height - footer
    scroll.frame = NSRect(x: 0, y: 0, width: width, height: bottom)
    divider.frame = NSRect(x: 0, y: bottom, width: width, height: 1)
    fixButton?.frame = NSRect(x: 6, y: bottom + 3, width: 106, height: 30)
    let leading: CGFloat = fixButton == nil ? 8 : 116
    docsButton.frame = NSRect(
      x: leading, y: bottom + 4, width: min(112, width - leading - 68), height: 28)
    copyButton.frame = NSRect(x: width - 66, y: bottom + 4, width: 28, height: 28)
    pinButton.frame = NSRect(x: width - 34, y: bottom + 4, width: 28, height: 28)
    body.autoresizingMask = [.width]
    body.setFrameSize(scroll.contentSize)
    body.textStorage?.setAttributedString(text)
    body.setSelectedRange(NSRange(location: 0, length: 0))
    if let container = body.textContainer { body.layoutManager?.ensureLayout(for: container) }
    body.sizeToFit()
    scroll.contentView.scroll(to: offset)
    scroll.reflectScrolledClipView(scroll.contentView)
  }
}

extension NSScrollView {
  func pageDocumentation(up: Bool) {
    let clip = contentView
    let step = max(1, clip.bounds.height - 20)
    let target = clip.bounds.minY + (up ? -step : step)
    clip.scroll(
      to: NSPoint(
        x: 0, y: max(0, min(target, (documentView?.frame.height ?? 0) - clip.bounds.height))))
    reflectScrolledClipView(clip)
  }
}
