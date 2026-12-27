import AppKit
import Testing

@testable import edit

// Probe TextKit 1 without modifying the backing string.
private final class FoldProbe: NSObject, NSLayoutManagerDelegate {
  var hidden = NSRange(location: 0, length: 0)
  func layoutManager(
    _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
    properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
    characterIndexes indexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange
  ) -> Int {
    var flags = Array(UnsafeBufferPointer(start: props, count: range.length))
    for i in flags.indices where NSLocationInRange(indexes[i], hidden) { flags[i] = .null }
    layoutManager.setGlyphs(
      glyphs, properties: flags, characterIndexes: indexes, font: font, forGlyphRange: range)
    return range.length
  }
}

@MainActor @Test func layoutProbe() throws {
  _ = NSApplication.shared
  let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 220, height: 400))
  let manager = try #require(view.layoutManager)
  let container = try #require(view.textContainer)
  let original = "x = call(100)\n  a\n  b\nend"
  let probe = FoldProbe()
  manager.delegate = probe
  view.string = original
  view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
  let selection = NSRange(location: 9, length: 3)
  view.setSelectedRange(selection)
  func point(_ i: Int) -> NSPoint {
    manager.ensureLayout(for: container)
    let glyph = manager.glyphIndexForCharacter(at: i)
    return manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
      .origin
  }
  let x = point(9).x
  view.textStorage?.addAttribute(.kern, value: 48.0, range: NSRange(location: 8, length: 1))
  #expect(point(9).x >= x + 47)
  let y = point(22).y
  probe.hidden = NSRange(location: 14, length: 8)
  manager.invalidateGlyphs(
    forCharacterRange: probe.hidden, changeInLength: 0, actualCharacterRange: nil)
  let folded = point(22).y

  #expect(folded < y)
  #expect(view.string == original && view.selectedRange() == selection)
  manager.delegate = nil
  container.widthTracksTextView = false
  container.containerSize = NSSize(width: 112, height: 1000)
  manager.invalidateGlyphs(
    forCharacterRange: NSRange(location: 0, length: original.utf16.count), changeInLength: 0,
    actualCharacterRange: nil)
  #expect(point(11).y > point(0).y)
  #expect(view.string == original && view.selectedRange() == selection)
}
@MainActor @Test func independentUpdates() async throws {
  let queue = DocumentUpdates()
  var seen = Set<Int>()
  queue.schedule(.hints, after: .seconds(1)) { seen.insert(0) }
  queue.schedule(.tokens, after: .zero) { seen.insert(1) }
  queue.schedule(.hints, after: .zero) { seen.insert(2) }
  for _ in 0..<100 where seen.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
  #expect(seen == [1, 2])
  queue.cancel()
}
