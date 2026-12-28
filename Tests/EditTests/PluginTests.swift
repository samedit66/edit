import PluginAPI
import SwiftUI
import Testing

@testable import MarkdownPlugin
@testable import edit

private struct TestViewer: ViewerProvider {
  let id = "test.viewer"
  @MainActor func open(_ url: URL) throws -> (@MainActor (PluginContext) -> AnyView)? {
    guard try Data(contentsOf: url).first == 42 else { return nil }
    return { _ in AnyView(Text("Viewer")) }
  }
}

extension ProjectTests {
  private func manifest(_ folder: String, _ contents: String) throws -> URL {
    let directory = root.appendingPathComponent("Plugins")
    let target = directory.appendingPathComponent(folder)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: target.appendingPathComponent("manifest.json"))
    return directory
  }

  @Test func validatePlugins() throws {
    defer { cleanup() }
    let source =
      #"{"apiVersion":1,"id":"notes","name":"Notes","files":{"extensions":["note"]},"editor":"core.text"}"#
    let directory = try manifest("A", source)
    for (i, pair) in [
      ("Version", source.replacingOccurrences(of: "Version\":1", with: "Version\":2")),
      ("Extra", source.dropLast() + ",\"bad\":true}"),
      ("DuplicateID", source.replacingOccurrences(of: "\"note\"", with: "\"other\"")),
      (
        "DuplicateExtension",
        source.replacingOccurrences(of: "notes", with: "other")
          .replacingOccurrences(of: "[\"note\"]", with: "[\"spare\",\"note\"]")
      ),
      (
        "Missing",
        source.replacingOccurrences(of: "notes", with: "lost")
          .replacingOccurrences(of: "\"note\"", with: "\"lost\"")
          .replacingOccurrences(of: "core.text", with: "other.editor")
      ),
      ("Invalid", "{"),
    ].enumerated() {
      _ = try manifest("B\(i)-\(pair.0)", String(pair.1))
    }
    let registry = ExtensionRegistry(directories: [directory])
    #expect(registry.diagnostics.count == 6)
    #expect(registry.creatable.count == 1)
    #expect(registry.resolve(root.appendingPathComponent("test.spare")) == nil)
    let url = root.appendingPathComponent("test.NOTE")
    try Data("custom".utf8).write(to: url)
    var doc = try Document(url, registry: registry)
    #expect(doc.format?.manifest.id == "notes")
    try doc.save("edited")
    #expect(try String(contentsOf: url, encoding: .utf8) == "edited")
    let hits = Hit.search(
      Entry.list(root), query: "edited", content: true, active: nil, draft: "", registry: registry)
    #expect(hits.map(\.item.url) == [url])
  }

  @Test func filenameConflicts() throws {
    defer { cleanup() }
    func register(_ id: String, _ names: [String]) throws -> URL {
      let list = String(decoding: try JSONEncoder().encode(names), as: UTF8.self)
      return try manifest(
        id,
        #"{"apiVersion":1,"id":"\#(id)","name":"Test","files":{"names":\#(list)},"editor":"core.text"}"#
      )
    }
    let directory = try register("a", ["TODO"])
    _ = try register("b", ["OTHER", "TODO"])
    _ = try register("c", ["../TODO"])
    _ = try register("d", ["ONE", "ONE"])
    let registry = ExtensionRegistry(directories: [directory])
    #expect(registry.diagnostics.count == 3)
    #expect(registry.creatable.isEmpty)
    #expect(registry.resolve(root.appendingPathComponent("TODO"))?.editable == true)
    #expect(registry.resolve(root.appendingPathComponent("OTHER")) == nil)
  }

  @Test func codeBlockLabelConflicts() throws {
    defer { cleanup() }
    func plugin(_ id: String, _ provider: String) throws -> URL {
      try manifest(
        id,
        """
        {
          "apiVersion": 1, "id": "\(id)", "name": "\(id)",
          "files": {"extensions": ["\(id)"]}, "editor": "core.text",
          "syntax": "markdown.syntax", "embeddedSyntax": {"example": "\(provider)"}
        }
        """)
    }
    let directory = try plugin("first", "markdown.syntax")
    _ = try plugin("second", "markdown.syntax")
    _ = try plugin("third", "missing.syntax")
    let registry = ExtensionRegistry(directories: [directory], syntaxes: [MarkdownSyntax()])
    #expect(registry.diagnostics.count == 2)
    #expect(registry.creatable.map { $0.manifest.id } == ["first"])
    #expect(Set(registry.embeddedSyntax.keys) == ["first", "example"])
  }

  @Test @MainActor func viewerAndFallback() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let directory = try manifest(
      "View",
      #"{"apiVersion":1,"id":"view","name":"View","files":{"extensions":["bin"]},"viewer":"test.viewer"}"#
    )
    let url = root.appendingPathComponent("item.bin")
    try Data([42]).write(to: url)
    let registry = ExtensionRegistry(directories: [directory], viewers: [TestViewer()])
    let model = Workspace(root: root, registry: registry)
    model.open(url)
    #expect(model.viewer?.url == url)
    #expect(!model.canSave)
    #expect(registry.creatable.isEmpty)
    model.closeFile()
    try Data([11]).write(to: url)
    model.open(url)
    #expect(model.unsupported == url)
    let empty = Workspace(root: root, registry: ExtensionRegistry(directories: [], previews: []))
    empty.open(file)
    #expect(empty.document?.url == file)
    #expect(empty.language == nil)
    empty.viewBytes()
    #expect(empty.raw?.data == (try? Data(contentsOf: file)))
  }

  @Test @MainActor func markdownSession() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    #expect(model.registry.diagnostics.isEmpty)
    #expect(model.registry.creatable.count == 19)
    let url = root.appendingPathComponent("README.MD")
    try Data("# Hello\nBody".utf8).write(to: url)
    try model.start(Target(url.path + ":2:1"))
    #expect(model.document?.format?.manifest.name == "Markdown")
    #expect(model.position.line == 2)
    model.editor.insertText("new ", replacementRange: model.editor.selectedRange())
    let selection = model.editor.selectedRange()
    model.switchView(preview: true)
    #expect(model.showingPreview)
    #expect(model.dirty)
    #expect(model.editor.string == "# Hello\nnew Body")
    model.switchView(preview: false)
    #expect(model.editor.selectedRange() == selection)
    model.switchView(preview: true)
    model.open(file)
    #expect(!model.showingPreview)
    #expect(try Document(url).text == "# Hello\nnew Body")
    #expect(model.document?.format?.manifest.name == "Text")
    model.switchView(preview: true)
    #expect(!model.showingPreview)
    let hits = Hit.search(Entry.list(root), query: "Body", content: true, active: nil, draft: "")
    #expect(hits.map(\.item.url) == [url])
    let invalid = root.appendingPathComponent("bad.markdown")
    try Data([0, 1]).write(to: invalid)
    model.open(invalid)
    #expect(model.unsupported == invalid)
    model.cancelPreview()
    #expect(model.activeURL == file)
  }

  @Test @MainActor func undoHistoryAcrossPreview() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    let md = root.appendingPathComponent("test.md")
    try Data("Hello".utf8).write(to: md)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
      styleMask: [.titled], backing: .buffered, defer: false)
    let scroll = NSScrollView()
    window.contentView = scroll
    model.open(md)
    scroll.documentView = model.editor
    model.editor.insertText("# ", replacementRange: NSRange(location: 0, length: 0))
    model.switchView(preview: true)
    scroll.documentView = nil
    model.switchView(preview: false)
    scroll.documentView = model.editor
    window.undoManager?.undo()
    #expect(model.editor.string == "Hello")
    window.undoManager?.redo()
    #expect(model.editor.string == "# Hello")
    model.switchView(preview: true)
    scroll.documentView = nil
    model.open(file)
    scroll.documentView = model.editor
    #expect(window.undoManager?.canUndo == false)
    #expect(try Document(md).text == "# Hello")
  }

  @Test func markdownBlocks() {
    defer { cleanup() }
    let html = MarkdownHTML.render("# Hello\n\n- one\n- two\n\n> quote\n\n```swift\nlet i = 1\n```")
    #expect(html.contains("<h1>Hello</h1>"))
    #expect(html.components(separatedBy: "<li>").count == 3)
    #expect(html.contains("<blockquote>"))
    #expect(html.contains("<pre><code>let i = 1</code></pre>"))
  }
}

@Test func codePreviewRemovesOneFinalNewline() {
  let html = MarkdownHTML.render("```sh\nuv sync --locked\n```\n\n```console\n$ echo Hi\nHi\n\n```")
  #expect(html.contains("<code>uv sync --locked</code>"))
  #expect(html.contains("<code>$ echo Hi\nHi\n</code>"))
}

extension ProjectTests {
  @Test @MainActor func customLaunchSession() throws {
    defer { cleanup() }
    let directory = try manifest(
      "Review",
      """
      {
        "apiVersion": 1, "id": "review", "name": "Review",
        "files": {"extensions": ["txt"]}, "editor": "core.text",
        "session": {"title": "Review Text", "actions": ["save", "closeFile", "saveAndClose"]}
      }
      """)
    let registry = ExtensionRegistry(directories: [directory])
    let model = Workspace(root: root, registry: registry)
    #expect(try model.launch(Target(file.path)))
    #expect(model.launchSession?.configuration.title == "Review Text")
    #expect(model.launchSession?.configuration.actions == [.save, .closeFile, .saveAndClose])
    #expect(model.cancelSession() == nil)
    model.closeFile()
    #expect(!model.atLaunchFile)
    model.returnToFile()
    #expect(model.atLaunchFile)
    #expect(model.finishLaunch())
  }
}

@Test func invalidSessionManifests() {
  for session in [
    "null", "{}", #"{"title":" ","actions":["cancel"]}"#,
    #"{"title":"Test","actions":[]}"#, #"{"title":"Test","actions":["cancel","cancel"]}"#,
    #"{"title":"Test","actions":["exit"]}"#,
    #"{"title":"Test","actions":["save"],"extra":true}"#,
  ] {
    let source = """
      {"apiVersion":1,"id":"review","name":"Review","files":{"extensions":["txt"]},
       "editor":"core.text","session":\(session)}
      """
    #expect(throws: (any Error).self) { try FormatManifest.parse(Data(source.utf8)) }
  }
}
