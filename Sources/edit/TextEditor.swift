import AppKit
import LanguageServer

final class TextEditor: NSTextView {
  let inlays = InlayHints()
  private(set) var pendingEdit: PresentationEdit?
  private var pendingHints: InlayHints.PendingEdit?
  let highlights = DocumentHighlights()
  lazy var completions = CompletionController(self)
  @objc func showCompletions() { completions.complete() }
  @objc func showSignature() { completions.signature() }

  override func insertText(_ string: Any, replacementRange: NSRange) {
    let value = (string as? NSAttributedString)?.string ?? string as? String
    let automatic = value?.count == 1 && !hasMarkedText() && selectedRange().length == 0
    completions.input = true
    super.insertText(string, replacementRange: replacementRange)
    completions.input = false
    if automatic, let value { completions.typed(value) } else { completions.dismiss() }
  }

  override func insertTab(_ sender: Any?) {
    guard workspace != nil, !hasMarkedText() else {
      super.insertTab(sender)
      return
    }
    shiftIndentation(backwards: false)
  }

  override func insertBacktab(_ sender: Any?) {
    guard workspace != nil, !hasMarkedText() else {
      super.insertBacktab(sender)
      return
    }
    shiftIndentation(backwards: true)
  }

  override func insertNewline(_ sender: Any?) {
    guard let workspace, !hasMarkedText(), isEditable else {
      super.insertNewline(sender)
      return
    }
    continueLine(workspace.newline)
  }

  override func paste(_ sender: Any?) {
    completions.dismiss()
    completions.input = true
    super.paste(sender)
    completions.input = false
    completions.selectionChanged()
  }

  override func deleteBackward(_ sender: Any?) {
    completions.input = true
    if !deleteIndentation() { super.deleteBackward(sender) }
    completions.input = false
    completions.typed("", deleting: true)
  }

  override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool
  {
    guard super.shouldChangeText(in: affectedCharRange, replacementString: replacementString) else {
      return false
    }
    pendingEdit = replacementString.map {
      PresentationEdit(range: affectedCharRange, replacement: $0, length: string.utf16.count)
    }
    pendingHints = inlays.prepareEdit(
      affectedCharRange, replacement: replacementString, editor: self)
    if let replacementString {
      completions.edited(affectedCharRange, length: replacementString.utf16.count)
    }
    return true
  }

  override func resignFirstResponder() -> Bool {
    let result = super.resignFirstResponder()
    if result { completions.dismiss() }
    return result
  }

  lazy var refactor = RenameController(self)
  weak var workspace: Workspace?
  var hoverRange: NSRange?
  var hoverOffset: Int?
  var definitionLink: NSRange?
  var diagnosticTip: DiagnosticTip?
  var diagnosticDelay: Task<Void, Never>?
  var hoverExit: Task<Void, Never>?
  private var diagnosticTracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let diagnosticTracking { removeTrackingArea(diagnosticTracking) }
    let area = NSTrackingArea(
      rect: .zero,
      options: [.activeInKeyWindow, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    diagnosticTracking = area
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    trackSymbol(
      at: convert(event.locationInWindow, from: nil),
      modifiers: event.modifierFlags)
  }

  override func flagsChanged(with event: NSEvent) {
    super.flagsChanged(with: event)
    guard let window else { return }
    let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
    if visibleRect.contains(point) {
      trackSymbol(at: point, modifiers: event.modifierFlags)
    }
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    if let (piece, _) = hintAt(convert(event.locationInWindow, from: nil)) {
      return hintMenu(piece)
    }
    let original = super.menu(for: event)
    guard let menu = original?.copy() as? NSMenu, let workspace else { return original }
    menu.insertItem(
      withTitle: "Format Document", action: #selector(formatDocument), keyEquivalent: "", at: 0
    ).target = self
    menu.insertItem(
      withTitle: "Format Selection", action: #selector(formatSelection), keyEquivalent: "", at: 0
    ).target = self
    guard let index = character(at: convert(event.locationInWindow, from: nil))
    else { return menu }
    guard
      workspace.languageService.canDefine || workspace.languageService.canImplement
        || workspace.languageService.capabilities.codeAction
        || workspace.languageService.capabilities.rename
        || workspace.languageService.capabilities.references
        || workspace.languageService.capabilities.typeDefinition
        || workspace.languageService.canHover
    else {
      return menu
    }
    menu.insertItem(.separator(), at: 0)
    for (title, action) in [
      ("Code Actions…", #selector(contextActions(_:))),
      ("Rename Symbol…", #selector(contextRename(_:))),
      ("Show Hover", #selector(contextHover(_:))),
      ("Find All References", #selector(contextReferences(_:))),
      ("Go to Type Definition", #selector(contextType(_:))),
      ("Go to Implementation", #selector(contextImplementation(_:))),
      ("Go to Definition", #selector(contextDefinition(_:))),
    ] {
      let item = menu.insertItem(withTitle: title, action: action, keyEquivalent: "", at: 0)
      item.target = self
      item.tag = index
    }
    return menu
  }
  @objc private func contextHover(_ item: NSMenuItem) { showHover(at: item.tag) }
  @objc private func contextDefinition(_ item: NSMenuItem) {
    workspace?.lookup(.definition, at: item.tag)
  }

  @objc private func contextReferences(_ item: NSMenuItem) {
    workspace?.search.references(at: item.tag)
  }
  @objc private func contextType(_ item: NSMenuItem) {
    workspace?.lookup(.typeDefinition, at: item.tag)
  }
  @objc private func contextImplementation(_ item: NSMenuItem) {
    workspace?.lookup(.implementation, at: item.tag)
  }

  override func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(formatSelection) {
      return workspace?.canFormat(selection: true) == true
    }
    if item.action == #selector(formatDocument) { return workspace?.canFormat() == true }
    if item.action == #selector(organizeImports) || item.action == #selector(showCodeActions)
      || item.action == #selector(contextActions(_:))
    {
      return workspace?.canRefactor == true
        && workspace?.languageService.capabilities.codeAction == true
    }
    if item.action == #selector(renameSymbol) || item.action == #selector(contextRename(_:)) {
      return workspace?.canRefactor == true
        && workspace?.languageService.capabilities.rename == true
    }
    if item.action == #selector(showCompletions) {
      return workspace?.languageService.completion != nil
    }
    if item.action == #selector(showSignature) {
      return workspace?.languageService.signature != nil
    }
    if item.action == #selector(contextHover(_:)) {
      return workspace?.languageService.canHover == true
    }
    if item.action == #selector(contextReferences(_:)) {
      return workspace?.languageService.capabilities.references == true
    }
    if item.action == #selector(contextType(_:)) {
      return workspace?.languageService.capabilities.typeDefinition == true
    }
    if item.action == #selector(contextImplementation(_:)) {
      return workspace?.languageService.canImplement == true
    }
    if item.action == #selector(contextDefinition(_:)) {
      return workspace?.languageService.canDefine == true
    }
    return super.validateMenuItem(item)
  }

  override func mouseExited(with event: NSEvent) {
    super.mouseExited(with: event)
    if event.trackingArea === diagnosticTracking {
      clearLink()
      let point = convert(event.locationInWindow, from: nil)
      // AppKit can send mouseExited when the pointer enters the tip’s scroll view.
      if diagnosticTip?.contains(point) == true {
        hoverExit?.cancel()
        hoverExit = nil
      } else if diagnosticTip?.pinned != true {
        hideDiagnostic()
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    cancelNavigation()
    completions.dismiss(reset: true)
    if let (piece, _) = hintAt(convert(event.locationInWindow, from: nil)),
      event.modifierFlags.contains(.command)
    {
      followHint(piece)
      return
    }
    if let action = symbolAction(event.modifierFlags),
      let index = character(at: convert(event.locationInWindow, from: nil)), word(at: index) != nil
    {
      workspace?.lookup(action, at: index)
      return
    }
    super.mouseDown(with: event)
    if event.clickCount == 1 && selectedRange().length == 0 {
      scheduleDiagnostic(at: convert(event.locationInWindow, from: nil))
    }
  }

  override func keyDown(with event: NSEvent) {
    // Option can produce a printable character instead of a menu equivalent.
    if event.keyCode == 3 && !hasMarkedText() {
      let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
      if flags == [.option, .shift] {
        formatDocument()
        return
      }
      if flags == [.control, .option] {
        formatSelection()
        return
      }
    }
    if let tip = diagnosticTip, tip.pinned {
      switch event.keyCode {
      case 116:
        tip.page(up: true)
        return
      case 121:
        tip.page(up: false)
        return
      default: break
      }
    }
    if event.keyCode == 53 && refactor.busy {
      refactor.cancel()
      return
    }
    cancelNavigation()
    if !completions.handle(event) { super.keyDown(with: event) }
  }

  override func scrollWheel(with event: NSEvent) {
    if let tip = diagnosticTip, tip.frame.contains(convert(event.locationInWindow, from: nil)) {
      // The inner scroll view can pass a gesture on at its bounds.
      return
    }
    cancelNavigation()
    completions.dismiss()
    super.scrollWheel(with: event)
  }

  var semanticTokens = [SemanticToken]()
  var diagnosticTheme = Theme.icy
  var diagnostics: [Diagnostic] = [] {
    didSet {
      guard !oldValue.isEmpty || !diagnostics.isEmpty else { return }
      let offset = hoverOffset
      let previous = offset.flatMap { diagnostic(at: $0, in: oldValue) }
      renderDiagnostics()
      if let offset {
        let current = diagnostic(at: offset)
        if previous?.message != current?.message || previous?.range != current?.range
          || previous?.severity != current?.severity
        {
          hideDiagnostic()
        } else if previous?.problem.provisional != current?.problem.provisional
          || previous?.problem.id != current?.problem.id
        {
          diagnosticTip?.updateQuickFixes(current)
        }
      }
    }
  }
  // SwiftUI detaches the editor during preview. Keep access to the window's
  // undo stack so switching documents while detached also clears old edits.
  private weak var lastHistory: UndoManager?

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    cancelNavigation()
    completions.dismiss(reset: true)
    if newWindow == nil { lastHistory = undoManager }
    super.viewWillMove(toWindow: newWindow)
  }

  // SwiftUI can attach the scroll view after the document has already loaded.
  enum ScrollTarget {
    case caret
    case offset(CGFloat)
  }
  var pendingScroll: ScrollTarget?
  var scrollY: CGFloat? {
    switch pendingScroll {
    case .offset(let y): y
    case .caret: nil
    case nil: enclosingScrollView?.contentView.bounds.minY
    }
  }

  func keepScroll() {
    if let y = scrollY { pendingScroll = .offset(y) }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil {
      DispatchQueue.main.async { [weak self] in self?.restoreScroll() }
    }
  }

  func restoreScroll() {
    guard let target = pendingScroll, let scroll = enclosingScrollView, window != nil else {
      return
    }
    scroll.layoutSubtreeIfNeeded()
    let clip = scroll.contentView
    guard clip.bounds.height > 0 else { return }
    pendingScroll = nil
    // Attaching preloaded text can shift the document frame during layout.
    // Align document and clip coordinates before restoring the saved offset.
    if let container = textContainer { layoutManager?.ensureLayout(for: container) }
    if frame.origin != .zero { setFrameOrigin(.zero) }
    switch target {
    case .caret:
      scrollRangeToVisible(selectedRange())
    case .offset(let y):
      let limit = max(0, bounds.height - clip.bounds.height)
      clip.scroll(to: NSPoint(x: 0, y: min(max(0, y), limit)))
      scroll.reflectScrolledClipView(clip)
    }
  }

  func resetHistory() {
    breakUndoCoalescing()
    (undoManager ?? lastHistory)?.removeAllActions()
  }

  let highlighting = SourceHighlighting()
  private var gutterColor = NSColor.secondaryLabelColor

  private var gutterFont = Typography.font(13)

  func resizeText(to size: Int) {
    hideDiagnostic()
    font = Typography.font(size)
    highlighting.restyle(self, size: size)
    gutterFont = Typography.font(max(10, size - 3))
    textContainerInset = NSSize(
      width: max(56, gutterFont.maximumAdvancement.width * 5 + 16), height: 20)
    inlays.layout(self)
    if window != nil { scrollRangeToVisible(selectedRange()) }
    needsDisplay = true
  }

  func apply(_ theme: Theme) {
    if theme != diagnosticTheme { hideDiagnostic() }
    diagnosticTheme = theme
    renderDiagnostics()
    backgroundColor = NSColor(theme.background)
    enclosingScrollView?.backgroundColor = backgroundColor
    textColor = NSColor(theme.text)
    highlighting.restyle(self, theme: theme)
    insertionPointColor = NSColor(theme.cursor)
    gutterColor = NSColor(theme.muted)
    selectedTextAttributes = [
      .backgroundColor: NSColor(theme.selection), .foregroundColor: NSColor(theme.prominent),
    ]
    needsDisplay = true
  }

  var whitespaceMode = WhitespaceMode.selection {
    didSet { if oldValue != whitespaceMode { needsDisplay = true } }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    drawWhitespace(in: dirtyRect, color: gutterColor)
    inlays.draw(self, dirty: dirtyRect)
  }
  var guideX: CGFloat? {
    guard let workspace, let limit = workspace.editorConfig.maxLineLength, let textContainer else {
      return nil
    }
    let advance = (" " as NSString).size(withAttributes: [
      .font: Typography.font(workspace.fontSize)
    ]).width
    return textContainerOrigin.x + textContainer.lineFragmentPadding + CGFloat(limit) * advance
  }

  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    if let x = guideX, x >= rect.minX && x < rect.maxX {
      gutterColor.withAlphaComponent(0.35).setFill()
      NSRect(x: floor(x), y: rect.minY, width: 1, height: rect.height).fill()
    }
    highlights.draw(in: self, dirty: rect)
    let origin = textContainerOrigin
    let attributes: [NSAttributedString.Key: Any] = [
      .font: gutterFont,
      .foregroundColor: gutterColor,
    ]
    enumerateLineNumbers(in: rect) { number, y in
      let label = String(number) as NSString
      label.draw(
        at: NSPoint(
          x: origin.x - 12 - label.size(withAttributes: attributes).width,
          y: origin.y + y + (font?.ascender ?? gutterFont.ascender) - gutterFont.ascender),
        withAttributes: attributes)
    }
  }

  func enumerateLineNumbers(in rect: NSRect, draw: (Int, CGFloat) -> Void) {
    guard let layout = layoutManager, let container = textContainer else { return }
    // AppKit can redraw offscreen rows or just the gutter.
    let rows = NSRect(
      x: 0, y: rect.minY - textContainerOrigin.y, width: container.size.width, height: rect.height)
    let glyphs = layout.glyphRange(forBoundingRect: rows, in: container)
    let drawLast =
      layout.extraLineFragmentTextContainer != nil
      && rows.intersects(layout.extraLineFragmentRect)
    let text = string as NSString
    var index = 0
    var number = 1
    while index < text.length {
      let glyph = layout.glyphIndexForCharacter(at: index)
      if glyph >= NSMaxRange(glyphs) && !drawLast { return }
      if NSLocationInRange(glyph, glyphs) {
        let fragment = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        if rows.intersects(fragment) { draw(number, fragment.minY) }
      }
      index = NSMaxRange(text.lineRange(for: NSRange(location: index, length: 0)))
      number += 1
    }
    if drawLast {
      draw(number, layout.extraLineFragmentRect.minY)
    }
  }

  override func didChangeText() {
    let pending = pendingHints
    pendingHints = nil
    inlays.clear(self)
    if !completions.input { completions.dismiss(reset: true) }
    super.didChangeText()
    pendingEdit = nil
    if let pending { inlays.restore(pending, editor: self) }
    needsDisplay = true
  }
}
