import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

@Test func editorConfigSyntax() throws {
  let registry = ExtensionRegistry.builtins
  let url = URL(fileURLWithPath: "/example/.editorconfig")
  let syntax = try #require(registry.resolve(url)?.syntax)
  #expect(registry.resolve(url.appendingPathExtension("sample")) == nil)
  let source = "# 🌊\n; comment\n[*.{swift,h}]\nindent_size = 3\nroot=true\ncustom=with # literal\n"
  let spans = syntax.spans(in: source)
  for (token, kind) in [
    ("# 🌊", SyntaxSpan.Kind.comment), ("; comment", .comment), ("[*.{swift,h}]", .heading),
    ("indent_size", .identifier), ("3", .number), ("true", .keyword), ("with # literal", .string),
  ] {
    #expect(spans.contains(SyntaxSpan((source as NSString).range(of: token), kind)))
  }
}

extension ProjectTests {
  @MainActor @Test func draftUsesDestinationCharset() throws {
    defer { cleanup() }
    let model = Workspace(root: root, hasProject: false)
    try model.newDraft()
    defer { model.discardDraft() }
    model.editor.insertText("abc", replacementRange: NSRange(location: 0, length: 0))
    try Data("root=true\n[*.md]\ncharset=utf-8-bom".utf8).write(
      to: root.appendingPathComponent(".editorconfig"))
    let saved = root.appendingPathComponent("saved.md")
    try model.saveDraft(to: saved)
    #expect(try Data(contentsOf: saved) == Data([0xef, 0xbb, 0xbf]) + Data("abc".utf8))
    #expect(model.editor.string == "abc")
  }

  @Test func documentBOM() throws {
    defer { cleanup() }
    let bom = Data([0xef, 0xbb, 0xbf])
    let source = "🌊 Привет\n"
    try (bom + Data(source.utf8)).write(to: file)
    var doc = try Document(file)
    #expect(doc.hasBOM && doc.text == source)
    let hits = Hit.search(Entry.list(root), query: "🌊", content: true, active: nil, draft: "")
    #expect(hits.first?.column == 1)
    #expect(try doc.replacingText("new").original == bom + Data("new".utf8))
    try doc.save("new")
    #expect(try Data(contentsOf: file) == bom + Data("new".utf8))
    try doc.save("new", bom: false)
    #expect(try Data(contentsOf: file) == Data("new".utf8))
    try bom.write(to: file)
    #expect(throws: EditError.conflict) { try doc.save("edit") }
    #expect(try Document(file).text.isEmpty)
  }

  @MainActor @Test func editorConfigCharset() throws {
    defer { cleanup() }
    let rules = root.appendingPathComponent(".editorconfig")
    let bom = Data([0xef, 0xbb, 0xbf])
    try Data("root=true\n[*]\ncharset=UTF-8-BOM".utf8).write(to: rules)
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    let original = try Data(contentsOf: file)
    #expect(!model.dirty)
    model.saveExplicitly()
    #expect(try Data(contentsOf: file) == bom + original)
    #expect(model.editor.string == "Привет\r\n🌊port\n")
    try Data("root=true\n[*]\ncharset=utf-8".utf8).write(
      to: rules, options: .atomic)
    model.checkDisk()
    model.saveExplicitly()
    #expect(try Data(contentsOf: file) == original)
  }
}

extension ProjectTests {
  @MainActor @Test func editorConfigBOMSession() throws {
    defer { cleanup() }
    let rules = root.appendingPathComponent(".editorconfig")
    let url = root.appendingPathComponent("COMMIT_EDITMSG")
    let bytes = Data([0xef, 0xbb, 0xbf]) + Data("original".utf8)
    try bytes.write(to: url)
    try Data("root=true\n[*]\ncharset=utf-8".utf8).write(to: rules)
    let model = Workspace(root: root)
    #expect(try model.launch(Target(url.path)))
    model.editor.string = "replacement"
    model.editor.didChangeText()
    model.save()
    #expect(try Data(contentsOf: url) == Data("replacement".utf8))
    #expect(model.cancelSession() == 1)
    #expect(try Data(contentsOf: url) == bytes)
  }
}

extension ProjectTests {
  @MainActor @Test func newBOMFile() throws {
    defer { cleanup() }
    let rules = root.appendingPathComponent(".editorconfig")
    try Data("root=true\n[*]\ncharset=utf-8-bom".utf8).write(to: rules)
    let url = root.appendingPathComponent("new.swift")
    let model = Workspace(root: root)
    try model.start(Target(url.path, allowNew: true))
    model.saveExplicitly()
    #expect(try Data(contentsOf: url) == Data([0xef, 0xbb, 0xbf]))
    #expect(model.editor.string.isEmpty)
    model.editor.insertText("abc", replacementRange: NSRange(location: 0, length: 0))
    model.save()
    #expect(try Data(contentsOf: url) == Data([0xef, 0xbb, 0xbf]) + Data("abc".utf8))
  }
}

@Test func missingLineLength() {
  let url = URL(fileURLWithPath: "/sample.txt")
  let request = FormattingRequest(
    source: "", file: url, project: url.deletingLastPathComponent(), selection: nil,
    options: FormattingOptions(tabSize: 4, insertSpaces: true))
  let tool = CLIFormatter(
    id: "echo", name: "Echo", language: "text", executable: "/bin/echo",
    arguments: ["--width={maxLineLength}"], selectionArguments: [])
  #expect(throws: RefactorError.self) { try request.arguments(for: tool) }
}

extension ProjectTests {
  @MainActor @Test func lineLengthGuide() throws {
    defer { cleanup() }
    let rules = root.appendingPathComponent(".editorconfig")
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    for value in ["50", "unset", "0", "-1", "off"] {
      try Data("root=true\n[*]\nmax_line_length=\(value)".utf8).write(to: rules, options: .atomic)
      model.checkDisk()
      if value == "50" {
        let x = try #require(model.editor.guideX)
        model.resizeFont(by: 2)
        #expect(try #require(model.editor.guideX) > x)
        model.resizeFont(by: -2)
      } else {
        #expect(model.editor.guideX == nil)
      }
    }
  }
}

@Test func detectedIndentation() {
  #expect(Indentation.detect("a\n  b\n    c\n  d\nend") == .init(spaces: true, size: 2))
  #expect(Indentation.detect("a\r\n    b\r\n    c\r\nend") == .init(spaces: true, size: 4))
  #expect(Indentation.detect("a\n\tb\n\t\tc\nend") == .init(spaces: false, size: nil))
  #expect(Indentation.detect("x\n  one") == nil)
  #expect(Indentation.detect("a\n\tb\n  c\n\td\n  e") == nil)
  #expect(Indentation.detect("a\n  b\n      c\n  d\ne") == nil)
}

extension ProjectTests {
  @MainActor @Test func indentationPrecedence() throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let rules = root.appendingPathComponent(".editorconfig")
    try Data("root=true\n".utf8).write(to: rules)
    try Data("a\n   b\n      c\nend".utf8).write(to: file)
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    #expect(model.indentation.size == 3)
    let registry = try #require(model.formatters)
    model.setIndentation(spaces: false)
    #expect(!model.indentation.spaces && model.indentation.size == 3)
    registry.resetIndentation()
    try Data("root=true\n[*]\nindent_size=unset\nindent_style=unset\ntab_width=invalid".utf8)
      .write(to: rules, options: .atomic)
    model.checkDisk()
    #expect(model.usesDetectedIndentation)
    model.setIndentation(size: 4)
    #expect(model.indentation.size == 4)
    registry.resetIndentation()
    #expect(model.usesDetectedIndentation && model.indentation.size == 3)
    registry.options = FormattingOptions(tabSize: 4, insertSpaces: true)
    try Data("root=true\n[*]\nindent_size=2\nindent_style=space\n".utf8).write(
      to: rules, options: .atomic)
    model.checkDisk()
    #expect(model.indentation.size == 2)
    registry.resetIndentation()
    #expect(!model.usesDetectedIndentation && model.indentation.size == 2)
    try Data("root=true\n".utf8).write(to: rules, options: .atomic)
    let tabs = root.appendingPathComponent("tabs.txt")
    try Data("a\n\tb\n\t\tc".utf8).write(to: tabs)
    model.open(tabs)
    #expect(model.usesDetectedIndentation && !model.indentation.spaces)
    model.setIndentation(size: 8)
    #expect(!model.indentation.spaces && model.indentation.size == 8)
  }
}

extension ProjectTests {
  @MainActor @Test func backspaceIndentation() throws {
    defer { cleanup() }
    let rules = root.appendingPathComponent(".editorconfig")
    try Data("root=true\n[*]\nindent_size=2\ntab_width=4\nindent_style=space".utf8).write(to: rules)
    let model = Workspace(root: root)
    model.open(file)
    let editor = model.editor
    for (input, expected) in [
      ("\t  ", "\t"), (" \t ", " \t"), ("a  ", "a "), ("🌊", ""),
      ("    ", "  "), ("   ", "  "), ("  ", ""), ("a ", "a"), ("a\n", "a"), ("🌊\n    ", "🌊\n  "),
    ] {
      editor.string = input
      editor.setSelectedRange(NSRange(location: input.utf16.count, length: 0))
      editor.deleteBackward(nil)
      #expect(editor.string == expected)
    }
    editor.string = "    a"
    editor.setSelectedRange(NSRange(location: 1, length: 2))
    editor.deleteBackward(nil)
    #expect(editor.string == "  a")
    try Data("root=true\n[*]\nindent_size=2\ntab_width=4\nindent_style=tab".utf8).write(
      to: rules, options: .atomic)
    model.checkDisk()
    editor.string = "\tx"
    editor.setSelectedRange(NSRange(location: 1, length: 0))
    editor.deleteBackward(nil)
    #expect(editor.string == "  x")
  }

  @MainActor @Test func backspaceUndo() throws {
    defer { cleanup() }
    try Data("root=true\n[*]\nindent_size=4".utf8).write(
      to: root.appendingPathComponent(".editorconfig"))
    try Data("    text".utf8).write(to: file)
    let model = Workspace(root: root)
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 500, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = model.editor
    model.open(file)
    let editor = model.editor
    editor.setSelectedRange(NSRange(location: 4, length: 0))
    editor.deleteBackward(nil)
    #expect(editor.string == "text")
    window.undoManager?.undo()
    #expect(editor.string == "    text")
    window.undoManager?.redo()
    #expect(editor.string == "text")
  }
}
