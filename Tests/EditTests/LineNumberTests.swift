import AppKit
import Testing

@testable import edit

@Test @MainActor func lineNumbersFollowRedrawnRows() throws {
  _ = NSApplication.shared
  let editor = TextEditor(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
  let layout = try #require(editor.layoutManager)
  let container = try #require(editor.textContainer)
  editor.resizeText(to: 14)
  editor.string = String(repeating: "word ", count: 30) + "\nsecond\n\nfourth\n"
  layout.ensureLayout(for: container)

  func numbers(in rows: NSRect) -> [Int] {
    let gutter = NSRect(
      x: 0, y: rows.minY + editor.textContainerOrigin.y, width: 40, height: rows.height)
    var result: [Int] = []
    editor.enumerateLineNumbers(in: gutter) { number, _ in result.append(number) }
    return result
  }

  let first = layout.lineFragmentRect(forGlyphAt: 0, effectiveRange: nil)
  let last = layout.extraLineFragmentRect
  let clip = NSClipView(frame: NSRect(x: 0, y: 0, width: 400, height: 50))
  clip.documentView = editor
  clip.scroll(to: .zero)
  #expect(numbers(in: first) == [1])
  #expect(numbers(in: last) == [5])
  #expect(numbers(in: first.union(last)) == [1, 2, 3, 4, 5])
}
