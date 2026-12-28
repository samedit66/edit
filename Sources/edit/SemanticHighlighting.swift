import LanguageServer
import SwiftUI

extension Theme {
  func semanticColor(_ token: SemanticToken) -> Color? {
    switch token.type {
    case "class", "type", "interface", "struct", "enum", "typeParameter", "namespace",
      "method", "function", "macro":
      return prominent
    case "parameter", "property", "event": return text
    case "enumMember": return atom
    case "variable": return token.readonly ? atom : text
    case "decorator": return keyword
    default: return nil
    }
  }
}

extension TextEditor {
  func paintTokens(_ layout: NSLayoutManager, length: Int) {
    for token in semanticTokens where NSMaxRange(token.range) <= length {
      if let color = diagnosticTheme.semanticColor(token) {
        layout.addTemporaryAttribute(
          .foregroundColor, value: NSColor(color), forCharacterRange: token.range)
      }
      if token.deprecated {
        layout.addTemporaryAttribute(
          .strikethroughStyle, value: NSUnderlineStyle.single.rawValue,
          forCharacterRange: token.range)
      }
    }
  }

  func watchViewport(_ clip: NSClipView) {
    NotificationCenter.default.removeObserver(
      self, name: NSView.boundsDidChangeNotification, object: nil)
    clip.postsBoundsChangedNotifications = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(viewportChanged), name: NSView.boundsDidChangeNotification,
      object: clip)
    clip.postsFrameChangedNotifications = true
    NotificationCenter.default.removeObserver(
      self, name: NSView.frameDidChangeNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(viewportChanged), name: NSView.frameDidChangeNotification,
      object: clip)
  }
  @objc func viewportChanged() {
    fitViewportWidth()
    inlays.resize(self)
    completions.fitViewport()
    diagnosticTip?.fitViewport()
    workspace?.languageService.viewportChanged()
  }
}
