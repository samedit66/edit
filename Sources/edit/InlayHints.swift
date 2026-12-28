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
    var abbreviated = false
  }
  private var layoutWidth: CGFloat = 0
  private var pieces = [Piece]()
  private var indents = [NSRange]()
  private var kerns = [NSRange]()
  // Only a server response for the current document can supply actionable hints.
  private var displayed = [PositionedHint]()
  var items: [PositionedHint] { window == nil ? [] : displayed }
  private(set) var window: NSRange?
  func clear(_ editor: TextEditor) {
    removeSpacing(editor)
    displayed.removeAll()
    window = nil
  }
  struct PendingEdit {
    let length: Int
    let hints: [PositionedHint]
  }

  func prepareEdit(_ range: NSRange, replacement: String?, editor: TextEditor) -> PendingEdit? {
    defer { clear(editor) }
    guard !displayed.isEmpty, let replacement, !editor.hasMarkedText(),
      let storage = editor.textStorage, NSMaxRange(range) <= storage.length
    else { return nil }

    let end = NSMaxRange(range)
    let delta = replacement.utf16.count - range.length
    let word = editor.word(at: end)
    let extendsWord = replacement.last.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false
    let hints = displayed.compactMap { item -> PositionedHint? in
      let offset = item.offset
      if offset < range.location { return item }
      // A type follows its identifier. Do not leave it inside a renamed word.
      if item.hint.kind == 1, let word, offset == NSMaxRange(word),
        word.location < end || extendsWord
      {
        return nil
      }
      if offset == range.location {
        if item.hint.kind == 2 {
          // A parameter precedes its argument, even when typing at its start.
          guard range.length == 0 || !replacement.isEmpty else { return nil }
          if !replacement.allSatisfy(\.isWhitespace) { return item }
        } else {
          guard range.length > 0 || replacement.first?.isWhitespace == true else { return nil }
          return item
        }
      }
      guard offset >= end else { return nil }
      if offset == end && item.hint.kind != 2 { return nil }
      return PositionedHint(offset: offset + delta, hint: item.hint)
    }
    return PendingEdit(length: storage.length + delta, hints: hints)
  }

  func restore(_ edit: PendingEdit, editor: TextEditor) {
    guard !edit.hints.isEmpty, let storage = editor.textStorage,
      storage.length == edit.length, !editor.hasMarkedText()
    else { return }
    let source = storage.string as NSString
    displayed = edit.hints.filter { item in
      let offset = item.offset
      guard
        offset == source.length
          || source.rangeOfComposedCharacterSequence(at: offset).location == offset
      else { return false }
      let start = offset == 0 || source.character(at: offset - 1) == 10
      return start == (item.hint.position.character == 0)
    }
    layout(editor)
  }

  func set(_ hints: [InlayHint], index: LineIndex, window: NSRange, editor: TextEditor) {
    let source = editor.string
    clear(editor)
    self.window = window
    displayed = hints.compactMap { hint in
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
    for span in kerns where NSMaxRange(span) <= storage.length {
      storage.removeAttribute(.kern, range: span)
    }
    kerns.removeAll(keepingCapacity: true)
    for span in indents where NSMaxRange(span) <= storage.length {
      if let style = editor.defaultParagraphStyle {
        storage.addAttribute(.paragraphStyle, value: style, range: span)
      } else {
        storage.removeAttribute(.paragraphStyle, range: span)
      }
    }
    indents.removeAll()
    storage.endEditing()
    editor.typingAttributes.removeValue(forKey: .kern)
    editor.typingAttributes[.paragraphStyle] = editor.defaultParagraphStyle
    editor.needsDisplay = true
  }

  func resize(_ editor: TextEditor) {
    if !displayed.isEmpty, editor.textContainer?.size.width != layoutWidth { layout(editor) }
  }

  func layout(_ editor: TextEditor) {
    removeSpacing(editor)
    guard !displayed.isEmpty, !editor.hasMarkedText(), let storage = editor.textStorage,
      let container = editor.textContainer, let manager = editor.layoutManager
    else { return }
    layoutWidth = container.size.width
    let text = editor.string as NSString
    let font = font(editor)
    func measure(_ label: String) -> CGFloat {
      ceil((label as NSString).size(withAttributes: [.font: font]).width)
    }
    // Measure the unmodified fragments first. TextKit cannot lay out during beginEditing.
    var remaining = [Int: CGFloat]()
    var reservations = [(Int, CGFloat, Bool)]()
    let groups = Dictionary(grouping: displayed, by: \.offset)
    for offset in groups.keys.sorted() where offset <= text.length {
      guard let group = groups[offset], let first = group.first else { continue }
      let start = first.hint.position.character == 0
      let anchor = start ? offset : offset - 1
      guard anchor >= 0, anchor < text.length else { continue }
      let glyph = manager.glyphIndexForCharacter(at: anchor)
      var run = NSRange()
      let line = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: &run)
      let free =
        remaining[run.location] ?? (layoutWidth - line.maxX - container.lineFragmentPadding - 2)
      let limit = min(free, layoutWidth * 0.4, font.pointSize * 20)
      var width: CGFloat = 0
      var parts = [Piece]()
      for item in group {
        let left: CGFloat = item.hint.paddingLeft ? 6 : 2
        let right: CGFloat = item.hint.paddingRight ? 6 : 2
        let budget = limit - width - left - right
        guard budget >= measure("…") else { break }
        let values = item.hint.parts.map(\.value)
        let widths = values.map(measure)
        if widths.reduce(0, +) > budget {
          // A parameter name must remain readable next to its argument.
          guard item.hint.kind != 2 else { break }
          let full = values.joined()
          var label = String(full.prefix(36))
          if let bracket = label.firstIndex(of: "["),
            measure(String(label[..<bracket]) + "[…]") <= budget
          {
            label = String(label[..<bracket]) + "[…]"
          } else {
            while !label.isEmpty && measure(label + "…") > budget { label.removeLast() }
            guard label.trimmingCharacters(in: .whitespaces).count >= 3 else { break }
            label += "…"
          }
          let w = measure(label)
          parts.append(
            Piece(
              item: item, part: 0, width: w, inset: width + left, label: label, abbreviated: true))
          width += left + w + right
          break
        }
        width += left
        for (i, label) in values.enumerated() {
          let w = widths[i]
          parts.append(Piece(item: item, part: i, width: w, inset: width, label: label))
          width += w
        }
        width += right
      }
      guard !parts.isEmpty else { continue }
      remaining[run.location] = free - width
      reservations.append((offset, width, start))
      for part in parts {
        pieces.append(
          Piece(
            item: part.item, part: part.part, width: part.width,
            inset: width - part.inset, label: part.label, abbreviated: part.abbreviated))
      }
    }
    storage.beginEditing()
    defer {
      storage.endEditing()
      editor.needsDisplay = true
    }
    for (offset, width, start) in reservations {
      if start {
        let paragraph = text.paragraphRange(for: NSRange(location: offset, length: 0))
        let style =
          editor.defaultParagraphStyle?.mutableCopy() as? NSMutableParagraphStyle
          ?? NSMutableParagraphStyle()
        style.firstLineHeadIndent = width
        storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        indents.append(paragraph)
      } else {
        guard offset > 0 else { continue }
        let previous = text.rangeOfComposedCharacterSequence(at: offset - 1)
        storage.addAttribute(.kern, value: width, range: previous)
        kerns.append(previous)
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
