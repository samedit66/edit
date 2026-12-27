import AppKit
import LanguageServer

@MainActor final class DocumentHighlights {
  private var task: Task<Void, Never>?
  private var word: NSRange?
  private(set) var marks: [(range: NSRange, write: Bool)] = []

  func clear(_ editor: TextEditor) {
    task?.cancel()
    task = nil
    word = nil
    if !marks.isEmpty {
      marks = []
      editor.needsDisplay = true
    }
  }

  func update(_ editor: TextEditor) {
    guard let service = editor.workspace?.languageService, service.capabilities.documentHighlight,
      editor.selectedRange().length == 0, !editor.hasMarkedText()
    else {
      clear(editor)
      return
    }
    let offset = editor.symbolOffset(at: editor.selectedRange().location)
    guard let range = editor.word(at: offset) else {
      clear(editor)
      return
    }
    guard range != word else { return }
    clear(editor)
    word = range
    task = Task { [weak self, weak editor, weak service] in
      do {
        try await Task.sleep(for: .milliseconds(200))
        guard let editor, let service, !editor.completions.active, !editor.hasMarkedText() else {
          self?.word = nil
          return
        }
        let items = try await service.highlights(at: offset)
        try Task.checkCancellation()
        guard let self, self.word == range else { return }
        let lines = LineIndex(editor.string)
        self.marks = items.compactMap {
          guard let span = lines.range($0.range, strict: true), span.length > 0 else { return nil }
          return (span, $0.kind == 3)
        }
        editor.needsDisplay = true
      } catch { if !Task.isCancelled { self?.word = nil } }
    }
  }

  // Draw behind the glyphs. The find bar and diagnostics own TextKit's
  // temporary attributes and can change them independently.
  func draw(in editor: TextEditor, dirty: NSRect) {
    guard !marks.isEmpty, let layout = editor.layoutManager, let container = editor.textContainer
    else { return }
    let origin = editor.textContainerOrigin
    let visible = layout.glyphRange(
      forBoundingRect: dirty.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
    let chars = layout.characterRange(forGlyphRange: visible, actualGlyphRange: nil)
    for mark in marks
    where NSIntersectionRange(chars, mark.range).length > 0
      && NSMaxRange(mark.range) <= editor.string.utf16.count
    {
      let glyphs = layout.glyphRange(forCharacterRange: mark.range, actualCharacterRange: nil)
      NSColor(editor.diagnosticTheme.accent).withAlphaComponent(mark.write ? 0.26 : 0.14).setFill()
      layout.enumerateEnclosingRects(
        forGlyphRange: glyphs, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0),
        in: container
      ) { rect, _ in
        NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y), xRadius: 3, yRadius: 3)
          .fill()
      }
    }
  }
}
