import AppKit
import MarkdownPlugin
import PluginAPI
import PythonPlugin
import Testing

@testable import edit

@Test func markdownAndEmbeddedPython() {
  let source =
    "# 🌊 Title\r\n\r\n**bold** and *italic* [link](url)\n```py\n# comment\ndef test():\n    return 42\n```\n## End"
  let spans = ExtensionRegistry.builtins.highlights(for: source, using: MarkdownSyntax())
  func tokens(_ kind: SyntaxSpan.Kind) -> [String] {
    spans.filter { $0.kind == kind }.map { (source as NSString).substring(with: $0.range) }
  }
  #expect(tokens(.heading) == ["# 🌊 Title", "## End"])
  #expect(tokens(.strong) == ["**bold**"])
  #expect(tokens(.emphasis) == ["*italic*"])
  #expect(tokens(.link) == ["[link](url)"])
  #expect(tokens(.keyword) == ["def", "return"])
  #expect(tokens(.comment) == ["# comment"])
  #expect(tokens(.number) == ["42"])
  let open = ExtensionRegistry.builtins.highlights(
    for: "~~~python\nreturn 1", using: MarkdownSyntax())
  #expect(open.contains { $0.kind == .keyword })
}

@Test func pythonTokens() {
  let code = "def greet():\n    '''if\n# inside'''\n    return f'hi # {name}' # end"
  let spans = PythonSyntax().spans(in: code)
  #expect(spans.map(\.kind) == [.keyword, .function, .string, .keyword, .string, .comment])
}

extension ProjectTests {
  @Test @MainActor func previewShortcut() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    let md = root.appendingPathComponent("README.md")
    try Data("# Hello".utf8).write(to: md)
    let menu = NSMenu()
    model.addPreviewCommand(to: menu)
    let key = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.command, .shift], timestamp: 0,
        windowNumber: 0, context: nil, characters: "V", charactersIgnoringModifiers: "V",
        isARepeat: false, keyCode: 9))
    model.open(md)
    let paste = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0, windowNumber: 0,
        context: nil, characters: "v", charactersIgnoringModifiers: "v", isARepeat: false,
        keyCode: 9))
    #expect(!menu.performKeyEquivalent(with: paste))
    #expect(!model.showingPreview)
    #expect(menu.performKeyEquivalent(with: key))
    #expect(model.showingPreview)
    #expect(menu.performKeyEquivalent(with: key))
    #expect(!model.showingPreview)
    model.open(file)
    menu.update()
    #expect(!model.canPreview)
    #expect(menu.items.first?.isEnabled == false)
  }

  @Test @MainActor func sourceStyling() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    prefs.set("", forKey: "server.python")
    let model = Workspace(root: root, preferences: prefs)
    let url = root.appendingPathComponent("test.md")
    let original = "# Title\n**bold**\n"
    try Data(original.utf8).write(to: url)
    model.open(url)
    let editor = model.editor
    let storage = try #require(editor.textStorage)
    func firstFont() -> NSFont? { storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont }
    editor.setSelectedRange(NSRange(location: 3, length: 0))
    func waitForFont(_ name: String) async throws {
      for _ in 0..<100 where firstFont()?.fontName != name {
        try await Task.sleep(for: .milliseconds(10))
      }
    }
    try await waitForFont("FiraCode-Bold")
    #expect(firstFont()?.fontName == "FiraCode-Bold")
    editor.apply(.violet)
    editor.resizeText(to: 20)
    #expect(firstFont()?.pointSize == 20)
    #expect(firstFont()?.fontName == "FiraCode-Bold")
    #expect(editor.selectedRange().location == 3)
    #expect(!model.dirty)
    #expect(editor.string == original)
    editor.insertText("", replacementRange: NSRange(location: 0, length: 2))
    try await waitForFont("FiraCode-Regular")
    #expect(firstFont()?.fontName == "FiraCode-Regular")
    model.closeFile()
    #expect(try Document(url).text == "Title\n**bold**\n")
    let py = root.appendingPathComponent("test.py")
    try Data("return 3".utf8).write(to: py)
    model.open(py)
    #expect(model.document?.format?.syntax?.id == "python.syntax")
    model.open(file)
    try await waitForFont("FiraCode-Regular")
    #expect(firstFont()?.fontName == "FiraCode-Regular")
    #expect(!model.dirty)
  }
}
