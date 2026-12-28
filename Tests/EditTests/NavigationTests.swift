import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

@Test func boundedNavigationHistory() {
  func place(_ line: Int) -> NavigationLocation {
    NavigationLocation(
      url: URL(fileURLWithPath: "/test.py"), position: Position(line: line), scroll: CGFloat(line))
  }
  var history = NavigationHistory()
  for i in 1...105 { history.record(place(i), to: place(i + 1)) }
  #expect(history.back.count == 100)
  #expect(history.back.first == place(6))
  history.consume(.back, from: place(106))
  #expect(history.next(.forward) == place(106))
  history.record(place(105), to: place(105))
  #expect(history.next(.forward) == place(106))
  history.record(place(105), to: place(120))
  #expect(history.forward.isEmpty)
  #expect(history.next(.back) == place(105))
}

private func target(_ file: URL, line: Int = 0, column: Int = 0) throws -> DefinitionTarget {
  let point = ["line": line, "character": column]
  let object: [String: Any] = [
    "uri": file.absoluteString, "range": ["start": point, "end": point],
  ]
  return try JSONDecoder().decode(
    DefinitionTarget.self, from: JSONSerialization.data(withJSONObject: object))
}

extension ProjectTests {
  @MainActor private func navigationWorkspace() -> Workspace {
    _ = NSApplication.shared
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    return Workspace(root: root, preferences: prefs)
  }

  @Test @MainActor func navigateDirtyBuffer() throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = navigationWorkspace()
    model.open(file)
    model.editor.insertText("test ", replacementRange: NSRange(location: 0, length: 0))
    let origin = model.position
    model.editor.pendingScroll = .offset(82)
    model.follow(try target(file, line: 1, column: 2))
    #expect(model.position == Position(line: 2, column: 2))
    #expect(model.dirty)
    #expect(try String(contentsOf: file, encoding: .utf8).hasPrefix("Привет"))
    model.goBack()
    #expect(model.position == origin)
    #expect(model.editor.scrollY == 82)
    model.goForward()
    #expect(model.position == Position(line: 2, column: 2))
    model.follow(try target(file, line: 1, column: 999))
    #expect(model.navigation.back.count == 1)
    model.follow(try target(URL(string: "untitled://unknown")!))
    #expect(model.document?.url == file)
    #expect(model.navigation.back.count == 1)
    let other = root.appendingPathComponent("other.txt")
    try Data("Hello".utf8).write(to: other)
    model.follow(try target(other, column: 2))
    #expect(!model.dirty)
    #expect(try String(contentsOf: file, encoding: .utf8).hasPrefix("test "))
    model.goBack()
    #expect(model.document?.url == file)
    #expect(model.position == Position(line: 2, column: 2))
    model.jump(Position())
    #expect(model.navigation.forward.isEmpty)
    model.closeFile()
  }

  @Test @MainActor func externalAndRemovedTargets() throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = navigationWorkspace()
    let outside = try ProjectTests()
    defer { outside.cleanup() }
    model.open(file)
    let expanded = model.expanded
    model.follow(try target(outside.file))
    #expect(model.document?.url == outside.file)
    #expect(model.root == root)
    #expect(model.path.hasSuffix(outside.file.lastPathComponent))
    #expect(model.expanded == expanded)
    let other = root.appendingPathComponent("local.txt")
    try Data("local".utf8).write(to: other)
    model.open(other)
    try FileManager.default.removeItem(at: outside.file)
    model.goBack()
    #expect(model.document?.url == file)
    #expect(model.navigation.back.isEmpty)
    try model.start(Target(outside.root.path))
    #expect(model.navigation.forward.isEmpty)
  }

  @MainActor @Test func typeAndHighlights() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("symbols")
    let editor = model.editor
    model.move(Position(column: 3))
    for _ in 0..<100 where editor.highlights.marks.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(editor.highlights.marks.first?.write == true)
    #expect(!model.dirty && model.navigation.back.isEmpty)
    model.goToTypeDefinition()
    for _ in 0..<100 where model.navigation.back.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.position.column == 1)
    model.goBack()
    #expect(model.position.column == 3)
    model.languageService.select(nil)
    #expect(editor.highlights.marks.isEmpty)
    await model.languageService.shutdown()
  }

  @MainActor func openNavigationFixture(_ mode: String) async throws -> Workspace {
    let model = navigationWorkspace()
    let service = model.languageService
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py").path
    service.registry.store(
      LanguageServerProvider(
        id: "nav", name: "Navigation", languageID: "python", executable: "/usr/bin/python3",
        arguments: [path, mode]))
    model.trustProject()
    service.registry.select("nav", language: "python")
    let py = root.appendingPathComponent("test.py")
    let source = mode == "formatOutside" ? "alpha = 2\nbeta = 3" : "alpha = 2"
    try Data(source.utf8).write(to: py)
    model.open(py)
    for _ in 0..<200 where !service.ready && service.state != .stopped {
      try await Task.sleep(for: .milliseconds(15))
    }
    return model
  }

  @Test @MainActor func symbolsAfterIndexing() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("indexing")
    let service = model.languageService
    #expect(try await service.documentSymbols().isEmpty)
    #expect(try await service.documentSymbols().first?.name == "alpha")
    await service.shutdown()
  }

  @Test(arguments: ["native", "fallback", "stub", "navigation"])
  @MainActor func implementationNavigation(_ mode: String) async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture(mode)
    #expect(model.languageService.canImplement)
    #expect(model.editor.symbolAction([.command, .option]) == .implementation)
    #expect(model.editor.symbolAction(.command) == .definition)
    model.move(Position(column: 3))
    model.goToImplementation()
    for _ in 0..<200 where model.navigation.back.isEmpty && model.navigationMessage == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    if mode == "stub" {
      #expect(model.navigationMessage == "Implementation not found")
      #expect(model.navigation.back.isEmpty)
    } else {
      #expect(model.position == Position())
      #expect(model.navigation.back.count == 1)
      model.goBack()
    }
    #expect(model.position.column == 3)
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("textDocument/implementation") == (mode != "navigation"))
    #expect(log.contains("textDocument/definition") == (mode != "native"))
    await model.languageService.shutdown()
  }

  @Test @MainActor func orderedRequestsAndHover() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("navigation")
    let service = model.languageService
    #expect(service.canDefine && service.canHover)
    model.editor.insertText("x", replacementRange: NSRange(location: 1, length: 0))
    let info = try await service.hover(at: 2)
    #expect(info?.contents == [.text("symbol: int")])
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    let change = try #require(log.range(of: "textDocument/didChange"))
    let hover = try #require(log.range(of: "textDocument/hover"))
    #expect(change.lowerBound < hover.lowerBound)
    model.move(Position(column: 3))
    model.goToDefinition()
    for _ in 0..<100 where model.navigation.back.isEmpty {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(model.position == Position())
    #expect(model.dirty)
    #expect(model.navigation.back.count == 1)
    model.goBack()
    #expect(model.position.column == 3)
    service.select(nil)
    #expect(!service.canHover && !service.canDefine)
    #expect(model.navigation.forward.count == 1)
    model.closeFile()
    await service.shutdown()
  }
}

@Test @MainActor func hoverFormatting() {
  _ = NSApplication.shared
  for theme in Theme.allCases {
    let text = DocumentationRenderer.render(
      message: "error",
      contents: [
        .markdown("```python\ndef hello()\n```\n**Description**\n- `name`"), .text("*raw*"),
      ], theme: theme)
    #expect(text.string == "error\n\ndef hello()\n\nDescription\n• name\n\n*raw*")
    #expect(
      (text.attribute(.font, at: 7, effectiveRange: nil) as? NSFont)?.fontName
        == Typography.font(13).fontName)
  }
}

extension ProjectTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_TY"] == "1"))
  @MainActor func realTyNavigation() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = navigationWorkspace()
    model.languageService.registry.select("python.ty", language: "python")
    model.trustProject()
    let module = root.appendingPathComponent("helper.py")
    let entry = root.appendingPathComponent("main.py")
    try Data("def greet(name: str) -> str:\n    return name\n".utf8).write(to: module)
    try Data("from helper import greet\r\nprint('🌊', greet('world'))\r\n".utf8).write(to: entry)
    model.open(entry)
    let service = model.languageService
    for _ in 0..<250 where !service.ready { try await Task.sleep(for: .milliseconds(20)) }
    let offset = (model.editor.string as NSString).range(of: "greet", options: .backwards).location
    let origin = Position.at(offset, in: model.editor.string)
    model.move(origin)
    let hover = try await service.hover(at: offset)
    #expect(hover?.range == NSRange(location: offset, length: 5))
    #expect(hover?.contents.isEmpty == false)
    model.goToDefinition()
    for _ in 0..<250 where model.document?.url == entry {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(model.document?.url == module)
    #expect(model.position == Position(line: 1, column: 5))
    model.goBack()
    #expect(model.document?.url == entry)
    #expect(model.position == origin)
    model.goForward()
    #expect(model.document?.url == module)
    await service.shutdown()
  }

  @Test @MainActor func gitNavigationAndHistory() throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = navigationWorkspace()
    let git = root.appendingPathComponent("COMMIT_EDITMSG")
    try Data("message".utf8).write(to: git)
    _ = try model.launch(Target(git.path))
    model.follow(try target(file))
    #expect(!model.atLaunchFile)
    model.goBack()
    #expect(model.atLaunchFile)
    #expect(model.launchSession != nil)
    #expect(model.finishLaunch())
  }
}
