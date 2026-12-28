import AppKit

enum WhitespaceMode: String, CaseIterable {
  case never = "Never"
  case selection = "Selection"
  case always = "Always"
}

extension TextEditor {
  func configureWrapping(_ wrap: Bool, in scroll: NSScrollView) {
    guard let container = textContainer else { return }
    let viewport = scroll.contentView
    scroll.hasHorizontalScroller = !wrap
    isHorizontallyResizable = !wrap
    autoresizingMask = wrap ? [.width] : []
    maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    container.widthTracksTextView = wrap
    let width = scroll.contentSize.width
    minSize.width = wrap ? 0 : width
    container.containerSize = NSSize(
      width: wrap ? max(0, width - 2 * textContainerInset.width) : CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude)
    if wrap {
      setFrameSize(NSSize(width: width, height: frame.height))
      viewport.scroll(to: NSPoint(x: 0, y: viewport.bounds.minY))
    } else {
      sizeToFit()
    }
    inlays.resize(self)
    if window != nil && pendingScroll == nil { scrollRangeToVisible(selectedRange()) }
    needsDisplay = true
  }

  func fitViewportWidth() {
    guard isHorizontallyResizable, let scroll = enclosingScrollView else { return }
    let width = scroll.contentSize.width
    guard width != minSize.width else { return }
    let wasAtMinimum = frame.width <= minSize.width
    minSize.width = width
    if wasAtMinimum || frame.width < width { sizeToFit() }
  }

  // Draw over TextKit's glyphs. No substitutions or attributes enter the buffer.
  func enumerateWhitespace(in rect: NSRect, draw: @escaping (Int, Bool, NSPoint) -> Void) {
    guard whitespaceMode != .never, let layout = layoutManager else { return }
    let selections = whitespaceMode == .selection ? selectedRanges.map(\.rangeValue) : []
    if whitespaceMode == .selection && !selections.contains(where: { $0.length > 0 }) { return }
    guard let container = textContainer else { return }
    let text = string as NSString
    let origin = textContainerOrigin
    let area = rect.offsetBy(dx: -origin.x, dy: -origin.y)
    let visible = layout.glyphRange(forBoundingRect: area, in: container)
    layout.enumerateLineFragments(forGlyphRange: visible) { line, used, _, glyphs, _ in
      guard used.intersects(area) else { return }
      // TextKit includes entire fragments even for a narrow horizontal viewport.
      var range = glyphs
      if self.isHorizontallyResizable && !area.contains(used) {
        let left = layout.glyphIndex(for: NSPoint(x: area.minX, y: used.midY), in: container)
        let right = layout.glyphIndex(for: NSPoint(x: area.maxX, y: used.midY), in: container)
        range = NSIntersectionRange(
          glyphs, NSRange(location: min(left, right), length: abs(right - left) + 1))
      }
      guard range.length > 0 else { return }
      let characters = layout.characterRange(forGlyphRange: range, actualGlyphRange: nil)
      let ranges =
        self.whitespaceMode == .always
        ? [characters] : selections.map { NSIntersectionRange($0, characters) }
      for span in ranges where span.length > 0 {
        for index in span.location..<NSMaxRange(span) {
          let c = text.character(at: index)
          guard c == 32 || c == 9 else { continue }
          let glyph = layout.glyphIndexForCharacter(at: index)
          let point = layout.location(forGlyphAt: glyph)
          draw(
            index, c == 9,
            NSPoint(x: origin.x + line.minX + point.x, y: origin.y + line.minY + point.y))
        }
      }
    }
  }

  func drawWhitespace(in rect: NSRect, color: NSColor) {
    guard whitespaceMode != .never else { return }
    let font =
      workspace.map { Typography.font($0.fontSize) } ?? font ?? Typography.font(Typography.standard)
    let attributes: [NSAttributedString.Key: Any] = [
      .font: font, .foregroundColor: color.withAlphaComponent(0.75),
    ]
    enumerateWhitespace(in: rect) { _, tab, baseline in
      let mark: NSString = tab ? "→" : "·"
      mark.draw(
        at: NSPoint(x: baseline.x, y: baseline.y - font.ascender), withAttributes: attributes)
    }
  }
}
