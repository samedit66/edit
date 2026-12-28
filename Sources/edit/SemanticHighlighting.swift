import LanguageServer
import SwiftUI

extension Theme {
  func semanticColor(_ token: SemanticToken) -> Color? {
    switch token.type {
    case "class", "type", "interface", "struct", "enum", "typeParameter", "namespace",
      "method", "function", "macro":
      return prominent
    case "parameter", "event": return text
    case "string", "constant": return self == .monochromator ? atom : nil
    case "variable", "property":
      // A generic server token must not mask a dictionary key or lexical constant.
      if self == .monochromator { return token.readonly ? atom : nil }
      return token.type == "variable" && token.readonly ? atom : text
    case "enumMember": return atom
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
    fitViewport()
    inlays.resize(self)
    completions.fitViewport()
    diagnosticTip?.fitViewport()
    workspace?.languageService.viewportChanged()
  }
}
