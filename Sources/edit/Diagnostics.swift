import AppKit
import LanguageServer

extension TextEditor {
  func renderDiagnostics() {
    guard let layout = layoutManager else { return }
    hideDiagnostic()
    definitionLink = nil
    let text = string as NSString
    let full = NSRange(location: 0, length: text.length)
    for key in [
      NSAttributedString.Key.underlineStyle, .underlineColor, .toolTip, .strikethroughStyle,
      .foregroundColor,
    ] {
      layout.removeTemporaryAttribute(key, forCharacterRange: full)
    }
    guard !hasMarkedText(), text.length > 0 else { return }
    paintTokens(layout, length: text.length)
    guard !diagnostics.isEmpty else { return }
    for item in diagnostics.sorted(by: { $0.severity > $1.severity }) {
      var range = item.range
      guard NSMaxRange(range) <= text.length else { continue }
      if range.length == 0 {
        range = text.rangeOfComposedCharacterSequence(at: min(range.location, text.length - 1))
      }
      if item.tags.contains(1) {
        layout.addTemporaryAttribute(
          .foregroundColor, value: NSColor(diagnosticTheme.muted), forCharacterRange: range)
      }
      if item.tags.contains(2) {
        layout.addTemporaryAttribute(
          .strikethroughStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: range)
      }
      let color =
        item.severity == 1
        ? diagnosticTheme.error
        : item.severity == 2
          ? diagnosticTheme.warning
          : (item.severity == 4 ? diagnosticTheme.muted : diagnosticTheme.accent)
      layout.addTemporaryAttributes(
        [
          .underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue,
          .underlineColor: NSColor(color), .toolTip: item.message,
        ], forCharacterRange: range)
    }
  }
}
