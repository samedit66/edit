import AppKit
import LanguageServer
import Testing

@testable import edit

@Test func editorConfigPatterns() {
  for (pattern, path, expected) in [
    ("*.swift", "src/a.swift", true), ("/a.swift", "src/a.swift", false),
    ("src/*.swift", "src/lib/a.swift", false), ("src/**/*.swift", "src/a.swift", true),
    ("src/**/a.?x", "src/lib/sub/a.ex", true), ("file[!ab]", "filea", false),
    ("[a-z]", "b", true), ("[a-z]", "-", false), ("[-az]", "-", true),
    (#"[a\-z]"#, "b", false), (#"[a\-z]"#, "-", true), (#"[\!a]"#, "!", true),
    ("*.{s,{ex,exs}}", "a.exs", true),
    ("file{-2..10}.txt", "file-1.txt", true), ("file{1..9}", "file10", false),
    (#"a\*.txt"#, "a*.txt", true), ("{x}", "x", false), ("**/a", "a", true),
    ("*.txt", "x.TXT", false), ("foo/", "foo", false),
  ] {
    #expect(EditorConfigGlob(pattern, path: path).matches == expected, "\(pattern) vs \(path)")
  }
}

extension ProjectTests {
  @Test func editorConfigHierarchy() throws {
    defer { cleanup() }
    let top = root.appendingPathComponent(".editorconfig")
    let local = file.deletingLastPathComponent().appendingPathComponent(".editorconfig")
    try Data(
      """
      \u{feff}ROOT = TRUE
      ; comment
      [*]
      indent_style = SPACE
      indent_size = 2
      [notes/*.{txt,md}]
      indent_size = 3
      tab_width = 8
      custom = test # literal
      """.utf8
    ).write(to: top)
    var resolver = EditorConfigResolver()
    let defaults = FormattingOptions(tabSize: 4, insertSpaces: false)
    let initial = resolver.resolve(file)
    #expect(initial.indentation(defaults: defaults) == Indentation(spaces: true, size: 3, width: 8))
    #expect(initial.values["custom"] == "test # literal")
    try Data("[server.txt]\r\nindent_size = unset\r\nindent_style = tab".utf8).write(to: local)
    let child = resolver.resolve(file)
    #expect(child.indentation(defaults: defaults) == Indentation(spaces: false, size: 8, width: 8))
    #expect(child.origins["indent_style"] == local && child.origins["tab_width"] == top)
    #expect(child.origins["indent_size"] == nil)
    try Data("root=true\n[*]\nindent_size=tab\ntab_width=5".utf8).write(to: local, options: .atomic)
    let reset = resolver.resolve(file)
    #expect(reset.values["custom"] == nil)
    #expect(reset.indentation(defaults: defaults).size == 5)
    try FileManager.default.removeItem(at: local)
    #expect(resolver.resolve(file) == initial)
  }

  @Test func editorConfigCleanup() {
    defer { cleanup() }
    var config = EditorConfig()
    config.merge(
      ["trim_trailing_whitespace": "true", "insert_final_newline": "true", "end_of_line": "crlf"],
      from: root)
    for (input, expected) in [
      ("", ""), ("   ", ""), ("a  \n🌊\t\rb   ", "a\r\n🌊\r\nb\r\n"), ("x\n\n", "x\r\n\r\n"),
      ("x  \r\n  ", "x\r\n"),
    ] {
      let result = config.cleanup(input).applying(to: input)
      #expect(result == expected)
      #expect(config.cleanup(result).changes.isEmpty)
    }
    config.merge(["insert_final_newline": "false", "end_of_line": "cr"], from: root)
    let source = "x \ny \r\n\n  "
    #expect(config.cleanup(source).applying(to: source) == "x\ry")
    config.merge(["trim_trailing_whitespace": "false", "end_of_line": "invalid"], from: root)
    #expect(config.cleanup("x  \n").applying(to: "x  \n") == "x  ")
  }

  @MainActor @Test func editorConfigTypingAndSave() throws {
    defer { cleanup() }
    let config = root.appendingPathComponent(".editorconfig")
    try Data(
      "root=true\n[*]\nindent_size=3\nindent_style=space\nend_of_line=lf\ntrim_trailing_whitespace=true\ninsert_final_newline=true"
        .utf8
    ).write(to: config)
    let model = Workspace(root: file.deletingLastPathComponent())
    let editor = model.editor
    model.open(file)
    #expect(editor.string == "Привет\r\n🌊port\n" && !model.dirty)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.insertTab(nil)
    #expect(editor.string.hasPrefix("   Привет"))
    editor.insertNewline(nil)
    #expect(editor.string.hasPrefix("   \n   Привет"))
    editor.string = "a\nb\nc"
    editor.setSelectedRange(NSRange(location: 0, length: 4))
    editor.insertTab(nil)
    #expect(editor.string == "   a\n   b\nc")
    editor.insertBacktab(nil)
    #expect(editor.string == "a\nb\nc")
    editor.string = "a \r\n🌊  "
    editor.didChangeText()
    model.save()
    #expect(try String(contentsOf: file, encoding: .utf8) == "a \r\n🌊  ")
    model.closeFile()
    #expect(try String(contentsOf: file, encoding: .utf8) == "a\n🌊\n")
    model.open(file)
    let interval = try #require(editor.defaultParagraphStyle?.defaultTabInterval)
    try Data("root=true\n[*]\nindent_style=tab\ntab_width=6\ninsert_final_newline=false".utf8)
      .write(to: config, options: .atomic)
    model.checkDisk()
    #expect(model.indentation == Indentation(spaces: false, size: 6, width: 6))
    #expect(editor.defaultParagraphStyle?.defaultTabInterval == 2 * interval)
    model.saveExplicitly()
    #expect(editor.string == "a\n🌊" && model.document?.text == editor.string)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.insertTab(nil)
    #expect(editor.string.hasPrefix("\t"))
  }

  @MainActor @Test func editorConfigFormatting() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    try Data(
      "root=true\n[*.py]\nindent_style=tab\nindent_size=3\ntab_width=2\ninsert_final_newline=true"
        .utf8
    ).write(to: root.appendingPathComponent(".editorconfig"))
    let model = try await openNavigationFixture("format")
    #expect(model.formatters?.options.tabSize == 4)
    model.formatters?.onSave = true
    model.saveExplicitly()
    for _ in 0..<150 where model.editor.refactor.busy {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(model.editor.string == "ALPHA = 2\n")
    #expect(model.document?.text == model.editor.string)
    await model.languageService.shutdown()
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("\"tabSize\": 3") && log.contains("\"insertSpaces\": false"))
  }
}

extension ProjectTests {
  @MainActor @Test func editorConfigCLI() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(
      root: root, preferences: try #require(UserDefaults(suiteName: root.lastPathComponent)))
    model.trustProject()
    try Data("root=true\n[*]\nindent_style=space\nindent_size=5".utf8).write(
      to: root.appendingPathComponent(".editorconfig"))
    let py = root.appendingPathComponent("file.py")
    try Data("a".utf8).write(to: py)
    model.open(py)
    await model.toolTask?.value
    let registry = try #require(model.formatters)
    registry.store(
      CLIFormatter(
        id: "echo", name: "Echo", language: "python", executable: "/bin/echo",
        arguments: ["{tabSize}", "{insertSpaces}"], selectionArguments: []))
    #expect(try await model.formatDocument())
    #expect(model.editor.string == "5 true\n")
    await model.languageService.shutdown()
  }

  @MainActor @Test func editorConfigNewDocument() throws {
    defer { cleanup() }
    let url = root.appendingPathComponent("new.unknown")
    try Data(
      "root=true\n[*]\nindent_size=2\ntab_width=4\nindent_style=tab\ninsert_final_newline=true".utf8
    ).write(to: root.appendingPathComponent(".editorconfig"))
    let model = Workspace(root: root)
    try model.start(Target(url.path, allowNew: true))
    model.saveExplicitly()
    #expect(try Data(contentsOf: url).isEmpty)
    model.editor.insertTab(nil)
    #expect(model.editor.string == "  ")
    model.editor.insertTab(nil)
    #expect(model.editor.string == "\t")
    model.saveExplicitly()
    #expect(try Data(contentsOf: url) == Data("\t\n".utf8))
    #expect(model.editor.selectedRange().location == 1)
  }
}

extension ProjectTests {
  @MainActor @Test func editorConfigUndo() throws {
    defer { cleanup() }
    let rules =
      "root=true\n[*]\ntrim_trailing_whitespace=true\nend_of_line=lf\ninsert_final_newline=true"
    try Data(rules.utf8).write(to: root.appendingPathComponent(".editorconfig"))
    let source = "🌊  \r\nHello  "
    try Data(source.utf8).write(to: file)
    let model = Workspace(root: root)
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 500, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = model.editor
    model.open(file)
    let caret = NSRange(location: 8, length: 0)
    model.editor.setSelectedRange(caret)
    model.saveExplicitly()
    #expect(model.editor.selectedRange().location == 5)
    #expect(model.editor.string == "🌊\nHello\n")
    window.undoManager?.undo()
    #expect(model.editor.string == source)
    #expect(model.editor.selectedRange() == caret)
    window.undoManager?.redo()
    try FileManager.default.removeItem(at: root.appendingPathComponent(".editorconfig"))
    model.checkDisk()
    #expect(model.editorConfig.values.isEmpty)
    #expect(model.newline == "\n")
  }
}
