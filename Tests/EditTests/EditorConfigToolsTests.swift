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
