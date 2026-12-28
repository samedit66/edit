import AppKit
import LanguageServer

private let diagnosticIndex = NSAttributedString.Key("edit.diagnosticIndex")

extension TextEditor {
  func diagnostic(at offset: Int, in items: [Diagnostic]? = nil) -> Diagnostic? {
    let diagnostics = items ?? self.diagnostics
    guard offset >= 0, offset < string.utf16.count,
      let index = layoutManager?.temporaryAttribute(
        diagnosticIndex, atCharacterIndex: offset, effectiveRange: nil) as? Int,
      diagnostics.indices.contains(index)
    else { return nil }
    return diagnostics[index]
  }

  func renderDiagnostics() {
    guard let layout = layoutManager else { return }
    definitionLink = nil
    let text = string as NSString
    let full = NSRange(location: 0, length: text.length)
    for key in [
      NSAttributedString.Key.underlineStyle, .underlineColor, diagnosticIndex, .strikethroughStyle,
      .foregroundColor,
    ] {
      layout.removeTemporaryAttribute(key, forCharacterRange: full)
    }
    guard !hasMarkedText(), text.length > 0 else { return }
    paintTokens(layout, length: text.length)
    guard !diagnostics.isEmpty else { return }
    for index in diagnostics.indices.sorted(by: {
      diagnostics[$0].severity > diagnostics[$1].severity
    }) {
      let item = diagnostics[index]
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
          .underlineColor: NSColor(color), diagnosticIndex: index,
        ], forCharacterRange: range)
    }
  }
}
