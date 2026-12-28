import AppKit
import LanguageServer
import Testing

@testable import edit

extension ProjectTests {
  @MainActor @Test func longMultipartHint() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("long-hint")
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 600, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = editor
    for _ in 0..<250 where editor.inlays.window == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    for size in [14, 24] {
      editor.resizeText(to: size)
      let boxes = editor.inlays.boxes(editor)
      #expect(boxes.map { $0.0.label }.joined() == ": tuple[…]")
      #expect(editor.anchor(at: 0).y == editor.anchor(at: 8).y)
      #expect(
        boxes.allSatisfy {
          $0.1.minX > editor.anchor(at: 4).x && $0.1.maxX < editor.anchor(at: 5).x
        })
    }
    await model.languageService.shutdown()
  }
}

@Test func previewRanges() throws {
  let text = "🌊 a + a\r\n"
  let plan = try #require(
    TextEditPlan(
      changes: [
        .init(range: NSRange(location: 3, length: 1), text: "long"),
        .init(range: NSRange(location: 7, length: 1), text: "x"),
        .init(range: NSRange(location: 8, length: 2), text: " "),
      ], in: text))
  let line = try #require(EditExcerpt.lines(text, plan: plan).first)
  #expect(line.after == plan.applying(to: text))
  #expect(line.inserted.map { (line.after as NSString).substring(with: $0) } == ["long", "x", " "])
  #expect(String(line.display(adding: false, color: .red).characters) == "🌊 a + a␍↵")
  #expect(String(line.display(adding: true, color: .green).characters) == "🌊 long + x·")
}

@Test func completionGeometry() throws {
  for width in [340, 540, 860] {
    let viewport = NSRect(x: 100, y: 120, width: CGFloat(width), height: 240)
    for y in [125, 226, 334] {
      let caret = NSRect(x: viewport.maxX - 5, y: CGFloat(y), width: 0, height: 20)
      let layout = try #require(
        CompletionLayout(
          viewport: viewport, caret: caret,
          listWidth: 338, listHeight: 230,
          text: NSAttributedString(string: String(repeating: "line\n", count: 100))))
      #expect(viewport.contains(layout.frame))
      #expect(!layout.list.intersects(layout.help))
      #expect(layout.list.height >= 23 && layout.help.height >= 40)
      #expect(layout.frame.maxY <= caret.minY || layout.frame.minY >= caret.maxY)
    }
  }
}

@Test func compactCompletionDescriptions() throws {
  for (detail, expected) in [
    ("bound method Path.absolute() -> Path", "Path"),
    ("Overload[(x: int) -> int, (x: str) -> str]", "Overload"),
    ("...", ""), ("…", ""), ("str", "str"),
  ] {
    let data = try JSONSerialization.data(
      withJSONObject: [
        "label": "example", "detail": detail, "labelDetails": ["description": detail],
      ] as [String: Any])
    let item = try JSONDecoder().decode(CompletionItem.self, from: data)
    #expect(item.compactDetail == expected)
  }
}

@MainActor @Test func documentationPaging() {
  let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 150))
  let text = CompletionDocumentation()
  scroll.hasVerticalScroller = true
  scroll.documentView = text
  text.display(
    NSAttributedString(string: String(repeating: "Documentation line\n", count: 100)),
    size: scroll.contentSize)
  scroll.contentView.scroll(to: .zero)
  #expect(text.frame.height > scroll.contentSize.height * 2)
  scroll.pageDocumentation(up: false)
  #expect(scroll.contentView.bounds.minY == scroll.contentView.bounds.height - 20)
  scroll.pageDocumentation(up: true)
  #expect(scroll.contentView.bounds.minY == 0)
}

extension ProjectTests {
  @MainActor @Test func continuousTypingKeepsInlayHints() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 720, 340), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = editor
    func waitForHints() async throws {
      for _ in 0..<250 where editor.inlays.window == nil {
        try await Task.sleep(for: .milliseconds(15))
      }
      try #require(editor.inlays.window != nil)
    }
    func offsets() -> [Int] { editor.inlays.boxes(editor).map { $0.0.item.offset } }
    try await waitForHints()
    let original = editor.inlays.boxes(editor).map { $0.1 }
    try #require(offsets() == [5, 5, 8])
    editor.setSelectedRange(NSRange(location: 9, length: 0))
    for ch in "345678" {
      editor.insertText(String(ch), replacementRange: editor.selectedRange())
      #expect(editor.inlays.boxes(editor).map { $0.1 } == original)
      try await Task.sleep(for: .milliseconds(75))
      #expect(offsets() == [5, 5, 8])
    }
    #expect(editor.string == "alpha = 2345678")
    #expect(editor.inlays.window == nil)
    #expect(editor.hintAt(NSPoint(x: original[1].midX, y: original[1].midY)) == nil)
    try await waitForHints()
    #expect(editor.hintAt(NSPoint(x: original[1].midX, y: original[1].midY)) != nil)

    editor.deleteBackward(nil)
    #expect(editor.string == "alpha = 234567")
    #expect(offsets() == [5, 5, 8])
    editor.insertText("🌊\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(offsets() == [8, 8, 11])
    editor.insertText("", replacementRange: NSRange(location: 0, length: 3))
    #expect(offsets() == [5, 5, 8])
    editor.insertText("s", replacementRange: NSRange(location: 5, length: 0))
    #expect(offsets() == [9])
    model.languageService.setHint(.enabled, enabled: false)
    #expect(offsets().isEmpty)
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func failedHintRefreshClearsProvisionalLabels() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("reject-hints")
    let editor = model.editor
    editor.setFrameSize(NSSize(width: 720, height: 340))
    for _ in 0..<250 where editor.inlays.window == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    try #require(editor.inlays.boxes(editor).count == 3)
    editor.insertText("", replacementRange: NSRange(location: 1, length: 4))
    #expect(editor.inlays.boxes(editor).map { $0.0.item.offset } == [4])
    for _ in 0..<250 where !editor.inlays.boxes(editor).isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(editor.inlays.boxes(editor).isEmpty)
    #expect(editor.textStorage?.attribute(.kern, at: 3, effectiveRange: nil) == nil)
    #expect(model.languageService.ready)
    await model.languageService.shutdown()
  }
}
