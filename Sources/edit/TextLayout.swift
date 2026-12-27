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
    let spacing =
      (textStorage?.attribute(.kern, at: offset, effectiveRange: nil) as? NSNumber)?.doubleValue
      ?? 0
    return NSPoint(
      x: rect.minX + max(0, rect.width - spacing) / 2 + textContainerOrigin.x,
      y: rect.midY + textContainerOrigin.y)
  }

  func characters(in area: NSRect) -> NSRange {
    guard let layout = layoutManager, let container = textContainer, !area.isEmpty else {
      return NSRange(location: 0, length: 0)
    }
    let origin = textContainerOrigin
    let visible = layout.glyphRange(
      forBoundingRect: area.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
    return layout.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
  }
}
