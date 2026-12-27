import AppKit
import LanguageServer

extension TextEditor {
  func renderDiagnostics() {
    guard let layout = layoutManager else { return }
    hideDiagnostic()
    definitionLink = nil
    let text = string as NSString
    let full = NSRange(location: 0, length: text.length)
    for key in [NSAttributedString.Key.underlineStyle, .underlineColor, .toolTip] {
      layout.removeTemporaryAttribute(key, forCharacterRange: full)
    }
    guard !hasMarkedText(), text.length > 0 else { return }
    guard !diagnostics.isEmpty else { return }
    for item in diagnostics.sorted(by: { $0.severity > $1.severity }) {
      var range = item.range
      guard NSMaxRange(range) <= text.length else { continue }
      if range.length == 0 {
        range = text.rangeOfComposedCharacterSequence(at: min(range.location, text.length - 1))
      }
      let color =
        item.severity == 1
        ? diagnosticTheme.error
        : item.severity == 2 ? diagnosticTheme.warning : diagnosticTheme.accent
      layout.addTemporaryAttributes(
        [
          .underlineStyle: NSUnderlineStyle.single.union(.patternDot).rawValue,
          .underlineColor: NSColor(color), .toolTip: item.message,
        ], forCharacterRange: range)
    }
  }
}
