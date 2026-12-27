import AppKit
import LanguageServer

enum HintSetting: String, CaseIterable {
  case enabled = "Show Inlay Hints"
  case types = "Type Hints"
  case parameters = "Parameter Hints"

  var key: String {
    switch self {
    case .enabled: "hints"
    case .types: "types"
    case .parameters: "parameters"
    }
  }
}

struct PositionedHint {
  let offset: Int
  let hint: InlayHint
}

@MainActor final class InlayHints {
  struct Piece {
    let item: PositionedHint
    let part: Int
    let width: CGFloat
    let inset: CGFloat
    let label: String
  }
  private var pieces = [Piece]()
  private var indents = [NSRange]()
  private(set) var items = [PositionedHint]()
  private(set) var window: NSRange?
  func clear(_ editor: TextEditor) {
    removeSpacing(editor)
    items.removeAll()
    window = nil
  }
  func set(_ hints: [InlayHint], index: LineIndex, window: NSRange, editor: TextEditor) {
    let source = editor.string
    clear(editor)
    self.window = window
    items = hints.compactMap { hint in
      guard let offset = index.offset(hint.position), offset >= window.location,
        offset <= NSMaxRange(window),
        Range(NSRange(location: offset, length: 0), in: source) != nil
      else { return nil }
      return PositionedHint(offset: offset, hint: hint)
    }.sorted { $0.offset < $1.offset }
    layout(editor)
  }
}
extension InlayHints {
  private func font(_ editor: TextEditor) -> NSFont {
    .monospacedSystemFont(ofSize: max(9, (editor.font?.pointSize ?? 14) * 0.82), weight: .regular)
  }
  private func removeSpacing(_ editor: TextEditor) {
    guard !pieces.isEmpty, let storage = editor.textStorage else { return }
    pieces.removeAll()
    storage.beginEditing()
    storage.removeAttribute(.kern, range: NSRange(location: 0, length: storage.length))
    for span in indents where NSMaxRange(span) <= storage.length {
      storage.removeAttribute(.paragraphStyle, range: span)
    }
    indents.removeAll()
    storage.endEditing()
    editor.typingAttributes.removeValue(forKey: .kern)
    editor.typingAttributes.removeValue(forKey: .paragraphStyle)
    editor.needsDisplay = true
  }

  // Reserve advance on the preceding character. Line starts have no such
  // character, so reserve the first-line indent instead.
  func layout(_ editor: TextEditor) {
    removeSpacing(editor)
    guard !items.isEmpty, !editor.hasMarkedText(), let storage = editor.textStorage else { return }
    let text = editor.string as NSString
    let font = font(editor)
    let limit = max(12, Int((editor.textContainer?.size.width ?? 600) / font.pointSize))
    storage.beginEditing()
    defer {
      storage.endEditing()
      editor.needsDisplay = true
    }
    for (offset, group) in Dictionary(grouping: items, by: \.offset) where offset <= text.length {
      var width: CGFloat = 0
      var parts = [Piece]()
      for item in group {
        if item.hint.paddingLeft { width += 4 }
        width += 2
        for (i, part) in item.hint.parts.enumerated() {
          let label =
            part.value.count > limit ? String(part.value.prefix(limit - 1)) + "…" : part.value
          let w = ceil((label as NSString).size(withAttributes: [.font: font]).width)
          parts.append(Piece(item: item, part: i, width: w, inset: width, label: label))
          width += w
        }
        width += item.hint.paddingRight ? 6 : 2
      }
      if group[0].hint.position.character == 0 {
        guard offset < text.length else { continue }
        let paragraph = text.paragraphRange(for: NSRange(location: offset, length: 0))
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = width
        storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        indents.append(paragraph)
      } else {
        guard offset > 0 else { continue }
        let previous = text.rangeOfComposedCharacterSequence(at: offset - 1)
        storage.addAttribute(.kern, value: width, range: previous)
      }
      for part in parts {
        pieces.append(
          Piece(
            item: part.item, part: part.part, width: part.width, inset: width - part.inset,
            label: part.label))
      }
    }
  }

  func boxes(_ editor: TextEditor) -> [(Piece, NSRect)] {
    guard !pieces.isEmpty, !editor.hasMarkedText(), let layout = editor.layoutManager else {
      return []
    }
    let origin = editor.textContainerOrigin
    let length = editor.string.utf16.count
    let visible = editor.characters(in: editor.visibleRect)
    let font = font(editor)
    let height = ceil(font.ascender - font.descender)
    return pieces.compactMap { piece in
      let i = piece.item.offset
      guard i <= length, i >= visible.location, i <= NSMaxRange(visible), length > 0 else {
        return nil
      }
      let glyph = layout.glyphIndexForCharacter(
        at: piece.item.hint.position.character == 0 ? i : max(0, i - 1))
      guard glyph < layout.numberOfGlyphs else { return nil }
      var run = NSRange()
      let line = layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &run)
      var right = line.maxX
      if i < length {
        let next = layout.glyphIndexForCharacter(at: i)
        if NSLocationInRange(next, run) {
          right =
            layout.lineFragmentRect(forGlyphAt: next, effectiveRange: nil).minX
            + layout.location(forGlyphAt: next).x
        }
      }
      let rect = NSRect(
        x: origin.x + right - piece.inset, y: origin.y + floor(line.midY - height / 2),
        width: piece.width, height: height)
      return (piece, rect)
    }
  }
  func draw(_ editor: TextEditor, dirty: NSRect) {
    guard !pieces.isEmpty else { return }
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font(editor), .foregroundColor: NSColor(editor.diagnosticTheme.muted),
    ]
    for (piece, rect) in boxes(editor) where rect.intersects(dirty) {
      (piece.label as NSString).draw(at: rect.origin, withAttributes: attributes)
    }
  }
}
