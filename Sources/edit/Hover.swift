import AppKit
import LanguageServer

extension TextEditor {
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
    hoverExit?.cancel()
    hoverExit = nil
    if let tip = diagnosticTip {
      guard !tip.pinned, !tip.contains(point) else { return }
      // Allow a slight detour around the word on the way to the popup controls.
      if !modifiers.contains(.command),
        tip.frame.union(tip.sourceRect).insetBy(dx: -18, dy: -18).contains(point)
      {
        hoverExit = Task { [weak self, weak tip] in
          do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
          guard let self, let tip, self.diagnosticTip === tip, !tip.pinned else { return }
          self.hideDiagnostic()
          self.scheduleDiagnostic(at: point)
        }
        return
      }
    }
    if modifiers.contains(.command), hintAt(point) != nil {
      clearLink()
      NSCursor.pointingHand.set()
      return
    }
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
    hoverExit?.cancel()
    hoverExit = nil
    diagnosticDelay?.cancel()
    diagnosticDelay = nil
    diagnosticTip?.fixRequest?.cancel()
    hoverRange = nil
    hoverOffset = nil
    if let tip = diagnosticTip, let focus = window?.firstResponder as? NSView,
      focus.isDescendant(of: tip)
    {
      window?.makeFirstResponder(self)
    }
    diagnosticTip?.removeFromSuperview()
    diagnosticTip = nil
  }

  func scheduleDiagnostic(at point: NSPoint) {
    guard Preferences.shared.bool(forKey: "showHover") else { return }
    if let tip = diagnosticTip, tip.pinned || tip.contains(point) { return }
    guard !completions.active else { return }
    if let (piece, rect) = hintAt(point) {
      hoverHint(piece, rect: rect)
      return
    }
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
    if let tip = diagnosticTip, tip.pinned, hoverOffset == index, tip.canToggleDocumentation {
      tip.toggleDocumentation()
      return
    }
    scheduleHover(at: index, point: anchor(at: index), pinned: true)
  }

  private func scheduleHover(at offset: Int, point: NSPoint, pinned: Bool) {
    hideDiagnostic()
    guard offset < string.utf16.count, !hasMarkedText() else { return }
    let issue = diagnostic(at: offset)
    let symbol = word(at: offset)
    let query = workspace?.languageService.canHover == true && (symbol != nil || pinned)
    guard issue != nil || query else { return }
    hoverOffset = offset
    hoverRange = symbol ?? NSRange(location: offset, length: 1)
    diagnosticDelay = Task { [weak self] in
      if !pinned {
        do {
          try await Task.sleep(
            for: .milliseconds(Preferences.shared.integer(forKey: "hoverDelay")))
        } catch { return }
      }
      guard !Task.isCancelled, let self, self.visibleRect.contains(point), !self.hasMarkedText()
      else { return }
      if let issue {
        self.presentHover(issue: issue, contents: [], point: point, pinned: pinned)
      }
      guard query, let result = try? await self.workspace?.languageService.hover(at: offset),
        !Task.isCancelled, self.visibleRect.contains(point), !self.hasMarkedText()
      else { return }
      if let range = result.range, NSLocationInRange(offset, range) { self.hoverRange = range }
      self.presentHover(issue: issue, contents: result.contents, point: point, pinned: pinned)
    }
  }

  func presentHover(
    issue: Diagnostic?, contents: [HoverContent], point: NSPoint, pinned: Bool
  ) {
    let docs = DocumentationRenderer.render(
      message: nil, contents: contents, theme: diagnosticTheme)
    if let tip = diagnosticTip {
      tip.setDocumentation(docs)
      return
    }
    guard issue != nil || docs.length > 0 else { return }
    let fix =
      issue != nil && Preferences.shared.bool(forKey: "showQuickFix")
      && workspace?.languageService.capabilities.codeAction == true
    let tip = DiagnosticTip()
    tip.configure(
      editor: self, issue: issue, documentation: docs, anchor: point,
      fixAt: fix ? hoverOffset : nil, pinned: pinned)
    guard !tip.frame.isEmpty else { return }
    if let offset = character(at: point), let word = word(at: offset), let layout = layoutManager,
      let container = textContainer
    {
      let glyphs = layout.glyphRange(forCharacterRange: word, actualCharacterRange: nil)
      let rect = layout.boundingRect(forGlyphRange: glyphs, in: container)
      tip.sourceRect = rect.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
    addSubview(tip)
    diagnosticTip = tip
    if let hoverOffset { tip.updateQuickFixes(diagnostic(at: hoverOffset)) }
  }
}
