import LanguageServer
import SwiftUI

extension Theme {
  func semanticColor(_ token: SemanticToken) -> Color? {
    switch token.type {
    case "class", "type", "interface", "struct", "enum", "typeParameter":
      return color(0x78E1D2, 0x90DBD6)
    case "method", "function", "macro": return accent
    case "parameter": return color(0xEEC39C, 0xF5C2B2)
    case "property", "event": return color(0xC4DDF6, 0xD6C8F6)
    case "enumMember": return warning
    case "variable": return token.readonly ? warning : text
    case "namespace": return color(0xB9BADF, 0xAABCE6)
    case "decorator": return color(0xF0AED1, 0xEEAFDE)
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
