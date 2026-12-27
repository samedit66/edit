import AppKit
import LanguageServer

extension TextEditor {
  func character(at point: NSPoint) -> Int? {
    guard let layout = layoutManager, let container = textContainer else { return nil }
    let location = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
    let glyph = layout.glyphIndex(for: location, in: container)
    guard glyph < layout.numberOfGlyphs,
      layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        .contains(location)
    else { return nil }
    return layout.characterIndexForGlyph(at: glyph)
  }

  func anchor(at offset: Int) -> NSPoint {
    guard let layout = layoutManager, let container = textContainer, offset >= 0,
      offset < string.utf16.count
    else { return visibleRect.origin }
    let glyph = layout.glyphIndexForCharacter(at: offset)
    let rect = layout.boundingRect(
      forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    return NSPoint(x: rect.midX + textContainerOrigin.x, y: rect.midY + textContainerOrigin.y)
  }

  func word(at offset: Int) -> NSRange? {
    let source = string as NSString
    guard offset >= 0, offset < source.length else { return nil }
    let separators = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(
      CharacterSet(charactersIn: "_")
    ).inverted
    let before = source.rangeOfCharacter(
      from: separators, options: .backwards, range: NSRange(location: 0, length: offset))
    let start = before.location == NSNotFound ? 0 : NSMaxRange(before)
    let after = source.rangeOfCharacter(
      from: separators, range: NSRange(location: offset, length: source.length - offset))
    let end = after.location == NSNotFound ? source.length : after.location
    guard end > offset else { return nil }
    return NSRange(location: start, length: end - start)
  }

  func cancelNavigation() {
    workspace?.cancelDefinition()
    hideDiagnostic()
    clearLink()
  }

  func clearLink() {
    guard definitionLink != nil else { return }
    definitionLink = nil
    renderDiagnostics()
    NSCursor.iBeam.set()
  }

  func symbolAction(_ modifiers: NSEvent.ModifierFlags) -> Workspace.SymbolAction? {
    guard modifiers.contains(.command), let service = workspace?.languageService else { return nil }
    if modifiers.contains(.option) { return service.canImplement ? .implementation : nil }
    return service.canDefine ? .definition : nil
  }

  func trackSymbol(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
    guard pinnedHover == nil else { return }
    if symbolAction(modifiers) != nil {
      hideDiagnostic()
      guard let offset = character(at: point), let range = word(at: offset) else {
        clearLink()
        return
      }
      if definitionLink == range {
        NSCursor.pointingHand.set()
        return
      }
      clearLink()
      definitionLink = range
      layoutManager?.addTemporaryAttributes(
        [
          .underlineStyle: NSUnderlineStyle.single.rawValue,
          .underlineColor: NSColor(diagnosticTheme.accent),
        ], forCharacterRange: range)
      NSCursor.pointingHand.set()
    } else {
      clearLink()
      scheduleDiagnostic(at: point)
    }
  }

  func hideDiagnostic() {
    diagnosticDelay?.cancel()
    diagnosticDelay = nil
    hoverRange = nil
    diagnosticTip?.removeFromSuperview()
    diagnosticTip = nil
    let popover = pinnedHover
    pinnedHover = nil
    popover?.close()
  }

  func scheduleDiagnostic(at point: NSPoint) {
    if let tip = diagnosticTip, tip.contains(point) { return }
    guard !completions.active else { return }
    guard !diagnostics.isEmpty || workspace?.languageService.canHover == true else { return }
    guard let offset = character(at: point) else {
      hideDiagnostic()
      return
    }
    if let hoverRange, NSLocationInRange(offset, hoverRange) { return }
    scheduleHover(at: offset, point: point, pinned: false)
  }

  func symbolOffset(at offset: Int) -> Int {
    word(at: offset) == nil && offset > 0 && word(at: offset - 1) != nil ? offset - 1 : offset
  }

  func showHover(at offset: Int) {
    completions.dismiss()
    guard offset >= 0, offset <= string.utf16.count else { return }
    let index = symbolOffset(at: offset)
    scheduleHover(at: index, point: anchor(at: index), pinned: true)
  }

  private func scheduleHover(at offset: Int, point: NSPoint, pinned: Bool) {
    hideDiagnostic()
    guard offset < string.utf16.count, !hasMarkedText() else { return }
    let message =
      layoutManager?.temporaryAttribute(.toolTip, atCharacterIndex: offset, effectiveRange: nil)
      as? String
    let symbol = word(at: offset)
    let query = workspace?.languageService.canHover == true && (symbol != nil || pinned)
    guard message != nil || query else { return }
    hoverRange = symbol ?? NSRange(location: offset, length: 1)
    diagnosticDelay = Task { [weak self] in
      if !pinned {
        do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
      }
      guard let self, self.visibleRect.contains(point), !self.hasMarkedText() else { return }
      if let message {
        self.presentHover(message: message, contents: [], point: point, pinned: pinned)
      }
      guard query, let result = try? await self.workspace?.languageService.hover(at: offset),
        !Task.isCancelled, self.visibleRect.contains(point), !self.hasMarkedText()
      else { return }
      if let range = result.range, NSLocationInRange(offset, range) { self.hoverRange = range }
      self.presentHover(message: message, contents: result.contents, point: point, pinned: pinned)
    }
  }

  private func presentHover(
    message: String?, contents: [HoverContent], point: NSPoint, pinned: Bool
  ) {
    let text = DocumentationRenderer.render(
      message: message, contents: contents, theme: diagnosticTheme)
    guard text.length > 0 else { return }
    let visible = visibleRect.insetBy(dx: 6, dy: 6)
    let fix =
      message != nil && !pinned && workspace?.languageService.capabilities.codeAction == true
    let width = min(
      520, visible.width, max(fix ? 168 : 0, ceil(text.size().width) + (pinned ? 56 : 34)))
    guard width > 32 else { return }
    let height =
      ceil(
        text.boundingRect(
          with: NSSize(width: width - 32, height: 100000),
          options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height) + 22
    if pinned {
      if let scroll = pinnedHover?.contentViewController?.view as? NSScrollView,
        let view = scroll.documentView as? NSTextView
      {
        view.textStorage?.setAttributedString(text)
        pinnedHover?.contentSize = NSSize(width: width, height: min(height, visible.height * 0.7))
        return
      }
      let popover = NSPopover()
      let controller = NSViewController()
      let scroll = NSTextView.scrollableTextView()
      guard let view = scroll.documentView as? NSTextView, window != nil else { return }
      view.isEditable = false
      view.textContainerInset = NSSize(width: 8, height: 8)
      view.backgroundColor = NSColor(diagnosticTheme.result)
      view.textStorage?.setAttributedString(text)
      controller.view = scroll
      popover.contentViewController = controller
      popover.contentSize = NSSize(width: width, height: min(height, visible.height * 0.7))
      popover.behavior = .transient
      popover.animates = false
      popover.delegate = self
      pinnedHover = popover
      popover.show(
        relativeTo: NSRect(x: point.x, y: point.y - 10, width: 1, height: 20), of: self,
        preferredEdge: .maxY)
      return
    }
    diagnosticTip?.removeFromSuperview()
    let tip = DiagnosticTip()
    tip.wantsLayer = true
    tip.layer?.backgroundColor = NSColor(diagnosticTheme.result).cgColor
    tip.layer?.cornerRadius = 7
    tip.layer?.borderWidth = 1
    tip.layer?.borderColor = NSColor(diagnosticTheme.muted).withAlphaComponent(0.5).cgColor
    let below = visible.maxY - point.y - 22
    let above = point.y - visible.minY - 22
    let h = min(height + (fix ? 30 : 0), visible.height * 0.55, max(below, above))
    guard h > 16 else { return }
    let x = max(visible.minX, min(point.x - 10, visible.maxX - width))
    let y = below >= h ? point.y + 22 : point.y - 22 - h
    tip.frame = NSRect(x: x, y: y, width: width, height: h)
    tip.configure(text, anchor: point, color: NSColor(diagnosticTheme.result))
    if let offset = character(at: point), let word = word(at: offset), let layout = layoutManager,
      let container = textContainer
    {
      let glyphs = layout.glyphRange(forCharacterRange: word, actualCharacterRange: nil)
      let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
      tip.sourceRect = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
    if fix, let index = character(at: point) {
      let button = NSButton(title: "Quick Fix…", target: self, action: #selector(quickFix(_:)))
      button.tag = index
      button.frame = NSRect(x: 6, y: 0, width: 105, height: 28)
      tip.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 30, right: 0)
      tip.addSubview(button)
      if tip.isFlipped { button.frame.origin.y = h - 29 }
    }
    addSubview(tip)
    diagnosticTip = tip
  }
}

extension TextEditor: NSPopoverDelegate {
  func popoverDidClose(_ notification: Notification) {
    guard notification.object as? NSPopover === pinnedHover else { return }
    pinnedHover = nil
    hideDiagnostic()
  }
}

final class DiagnosticTip: NSScrollView {
  var sourceRect = NSRect.zero
  private var anchor = NSPoint.zero
  var stringValue: String { (documentView as? NSTextView)?.string ?? "" }

  func contains(_ point: NSPoint) -> Bool {
    if frame.contains(point) || sourceRect.contains(point) { return true }
    // Bridge the full width of the word to the near edge of the popup.
    let edge = anchor.y < frame.minY ? frame.minY : frame.maxY
    let fraction = (point.y - anchor.y) / (edge - anchor.y)
    let left = sourceRect.isEmpty ? anchor.x : sourceRect.minX
    let right = sourceRect.isEmpty ? anchor.x : sourceRect.maxX
    return (0...1).contains(fraction)
      && point.x >= left + (frame.minX - left) * fraction - 4
      && point.x <= right + (frame.maxX - right) * fraction + 4
  }

  func configure(_ text: NSAttributedString, anchor: NSPoint, color: NSColor) {
    self.anchor = anchor
    hasVerticalScroller = true
    autohidesScrollers = true
    backgroundColor = color
    let body = NSTextView(frame: NSRect(origin: .zero, size: contentSize))
    body.isEditable = false
    body.isSelectable = true
    body.isVerticallyResizable = true
    body.autoresizingMask = [.width]
    body.textContainer?.widthTracksTextView = true
    body.textContainerInset = NSSize(width: 8, height: 7)
    body.backgroundColor = color
    documentView = body
    body.textStorage?.setAttributedString(text)
    if let container = body.textContainer { body.layoutManager?.ensureLayout(for: container) }
    body.sizeToFit()
    contentView.scroll(to: .zero)
  }
}
