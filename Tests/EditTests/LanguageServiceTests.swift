import AppKit
import PluginAPI
import Testing

@testable import edit

extension ProjectTests {
  @MainActor private func waitFor(_ condition: () -> Bool) async throws {
    for _ in 0..<250 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(condition())
  }

  @Test @MainActor func detachedRustConfiguration() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    _ = NSApplication.shared
    let model = Workspace(root: root, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py")
    let server = try fakeTool("rust-analyzer")
    try Data("#!/bin/sh\nexec /usr/bin/python3 \"\(script.path)\" detached\n".utf8).write(
      to: server)
    let settings = ToolSettings(
      defaults: model.languageService.registry.preferences,
      workspace: root, language: "rust", folder: root)
    settings.pin("rust-analyzer", server.path)
    let first = try fixture("first.rs", "fn first() {}")
    let second = try fixture("second.rs", "fn second() {}")
    model.trustProject()
    let service = model.languageService
    do {
      for file in [first, second, first] {
        model.open(file)
        await model.toolTask?.value
        try await waitFor { service.ready }
        try await waitFor { model.editor.diagnostics.first?.message == "detached\n42" }
      }
    } catch {
      await service.shutdown()
      throw error
    }
    await service.shutdown()
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    let methods = log.split(separator: "\n").compactMap { line -> String? in
      guard !line.hasPrefix("response ") else { return nil }
      let method = String(line.split(separator: " ")[2])
      return [
        "initialize", "textDocument/didOpen", "workspace/didChangeConfiguration",
        "rust-analyzer/reloadWorkspace",
      ].contains(method) ? method : nil
    }
    #expect(
      methods == [
        "initialize", "textDocument/didOpen", "workspace/didChangeConfiguration",
        "rust-analyzer/reloadWorkspace", "textDocument/didOpen", "textDocument/didOpen",
      ])
  }

  @Test @MainActor func switchServers() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: prefs)
    model.trustProject()
    let service = model.languageService
    let registry = service.registry
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py").path
    for name in ["first", "second"] {
      registry.store(
        LanguageServerProvider(
          id: name, name: name, languageID: "python", executable: "/usr/bin/python3",
          arguments: [path, name]))
    }
    registry.select("first", language: "python")
    let py = root.appendingPathComponent("a.py")
    try Data("a = 1".utf8).write(to: py)
    model.open(py)
    let openingRevision = service.revision
    try await waitFor { model.editor.diagnostics.first?.message == "first\n42" }
    #expect(service.revision == openingRevision)
    let editor = model.editor
    editor.setFrameSize(NSSize(width: 520, height: 260))
    let container = try #require(editor.textContainer)
    let layout = try #require(editor.layoutManager)
    layout.ensureLayout(for: container)
    let glyph = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 1), in: container)
    let point = NSPoint(
      x: editor.textContainerOrigin.x + glyph.midX,
      y: editor.textContainerOrigin.y + glyph.midY)
    editor.scheduleDiagnostic(at: point)
    try await waitFor { editor.diagnosticTip != nil }
    let tip = try #require(editor.diagnosticTip)
    #expect(tip.stringValue == "Error   42\n\nfirst")
    #expect(editor.visibleRect.contains(tip.frame))
    editor.scheduleDiagnostic(at: NSPoint(x: tip.frame.midX, y: tip.frame.midY))
    #expect(editor.diagnosticTip === tip)
    #expect(tip.hitTest(NSPoint(x: tip.frame.midX, y: tip.frame.midY)) != nil)
    let longTip = DiagnosticTip()
    longTip.configure(
      editor: editor, issue: nil,
      documentation: NSAttributedString(
        string: String(repeating: "long line of documentation\n", count: 100)),
      anchor: point, fixAt: nil, pinned: false)
    #expect(longTip.contains(NSPoint(x: point.x, y: point.y + 11)))
    let body = try #require(longTip.scroll.documentView as? NSTextView)
    body.scrollRangeToVisible(NSRange(location: body.string.utf16.count, length: 0))
    #expect(longTip.scroll.contentView.bounds.minY > 0)
    #expect(!model.dirty)
    editor.scheduleDiagnostic(at: .zero)
    #expect(editor.diagnosticTip == nil)
    editor.scheduleDiagnostic(at: point)
    model.editor.insertText("2", replacementRange: NSRange(location: 4, length: 1))
    #expect(editor.diagnosticDelay == nil)
    service.select("second")
    // The usual one-second autosave may fire during server initialization.
    #expect(model.dirty)
    #expect(model.editor.diagnostics.isEmpty)
    try await waitFor { model.editor.diagnostics.first?.message == "second\n42" }
    #expect(model.editor.string == "a = 2")
    if !model.dirty { #expect(try String(contentsOf: py, encoding: .utf8) == "a = 2") }
    #expect(
      model.editor.layoutManager?.temporaryAttribute(
        .underlineColor, atCharacterIndex: 0, effectiveRange: nil) != nil)
    model.save()
    model.open(file)
    #expect(model.editor.diagnostics.isEmpty)
    model.open(py)
    try await waitFor { !model.editor.diagnostics.isEmpty }
    service.select(nil)
    #expect(service.selected == nil)
    await service.shutdown()
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("\"text\": \"a = 2\""))
    #expect(log.components(separatedBy: "second initialize ").count == 2)
    #expect(log.components(separatedBy: " exit ").count == 3)
    #expect(registry.selected("python", fallback: "python.basedpyright") == nil)
    registry.remove(registry.servers("python").last!)
    #expect(registry.servers("python").map(\.id) == ["python.basedpyright", "python.ty", "first"])
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_TY"] == "1"))
  @MainActor func realTy() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: prefs)
    model.languageService.registry.select("python.ty", language: "python")
    model.trustProject()
    let py = root.appendingPathComponent("a.py")
    try Data("a: int = 1\r\n".utf8).write(to: py)
    model.open(py)
    try await waitFor { model.languageService.ready }
    model.editor.insertText("\"abc\"", replacementRange: NSRange(location: 9, length: 1))
    #expect(model.dirty)
    try await waitFor {
      model.editor.diagnostics.first?.message.contains("invalid-assignment") == true
    }
    #expect(model.editor.diagnostics.first?.range == NSRange(location: 9, length: 5))
    model.editor.insertText("2", replacementRange: NSRange(location: 9, length: 5))
    try await Task.sleep(for: .milliseconds(350))
    #expect(model.editor.diagnostics.isEmpty)
    model.closeFile()
    await model.languageService.shutdown()
  }
}

@Test func serverManifest() throws {
  let manifest =
    #"{"apiVersion":1,"id":"example","name":"Example","files":{"extensions":["eg"]},"editor":"core.text","languageServer":{"languageId":"python"}}"#
  #expect(try FormatManifest.parse(Data(manifest.utf8)).languageServer?.languageId == "python")
  let viewer = manifest.replacingOccurrences(of: "editor", with: "viewer")
  #expect(throws: InvalidManifest.self) { try FormatManifest.parse(Data(viewer.utf8)) }
  let command = manifest.replacingOccurrences(of: "languageId", with: "command")
  #expect(throws: (any Error).self) { try FormatManifest.parse(Data(command.utf8)) }
}

extension ProjectTests {
  @Test func findServer() throws {
    defer { cleanup() }
    let path = root.appendingPathComponent("test-server").path
    let fm = FileManager.default
    #expect(fm.createFile(atPath: path, contents: Data()))
    #expect(LanguageServerRegistry.executable(path) == nil)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
    #expect(
      LanguageServerRegistry.executable("test-server", path: "relative:" + root.path)?.path == path)
    #expect(LanguageServerRegistry.executable(path, path: "")?.path == path)
    #expect(LanguageServerRegistry.executable(root.path) == nil)
  }

  @Test @MainActor func missingServer() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: prefs)
    model.trustProject()
    let service = model.languageService
    let broken = LanguageServerProvider(
      id: "missing", name: "Missing", languageID: "python", executable: "/missing/ty", arguments: []
    )
    service.registry.store(broken)
    service.registry.select(broken.id, language: "python")
    model.open(file)
    model.selectLanguage(model.registry.resolve(URL(fileURLWithPath: "a.py")))
    await model.toolTask?.value
    #expect(service.state == .unavailable)
    #expect(service.guidance?.contains("Project Tools") == true)
    #expect(service.serverMessage?.contains("couldn’t find") == true)
    #expect(model.canSave && model.warning == nil)
    model.resetLanguage()
    #expect(service.selected == nil)
    await service.shutdown()
  }
}
extension ProjectTests {
  @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_TY"] == "1"))
  @MainActor func realScrollableHover() async throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    model.languageService.registry.select("python.ty", language: "python")
    model.trustProject()
    let py = root.appendingPathComponent("hover.py")
    let doc = (1...80).map { "Paragraph \($0) with documentation." }.joined(separator: "\n\n")
    try Data("class ExampleDocumentation:\n    \"\"\"\(doc)\"\"\"\n\nExampleDocumentation()\n".utf8)
      .write(to: py)
    model.open(py)
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 680, height: 400), styleMask: [.titled],
      backing: .buffered, defer: false)
    let scroll = NSScrollView()
    window.contentView = scroll
    editor.setFrameSize(NSSize(width: 680, height: 400))
    scroll.documentView = editor
    defer { withExtendedLifetime(window) {} }
    scroll.layoutSubtreeIfNeeded()
    try await waitFor { model.languageService.ready }
    let layout = try #require(editor.layoutManager)
    layout.ensureLayout(for: try #require(editor.textContainer))
    let start = editor.anchor(at: 6)
    editor.trackSymbol(at: start, modifiers: [])
    try await waitFor { editor.diagnosticTip?.stringValue.contains("Paragraph 80") == true }
    let tip = try #require(editor.diagnosticTip)
    editor.renderDiagnostics()
    #expect(editor.diagnosticTip === tip)
    let end = editor.anchor(at: 23)
    editor.trackSymbol(at: end, modifiers: [])
    for i in 1...8 {
      let point = NSPoint(x: end.x, y: end.y + CGFloat(i) * 4)
      editor.trackSymbol(at: point, modifiers: [])
    }
    try #require(editor.diagnosticTip === tip)
    // Briefly cross the punctuation next to the word before entering the scroll view.
    editor.trackSymbol(at: NSPoint(x: tip.sourceRect.maxX + 13, y: end.y), modifiers: [])
    let exit = try #require(editor.hoverExit)
    editor.trackSymbol(at: NSPoint(x: tip.frame.midX, y: tip.frame.midY), modifiers: [])
    await exit.value
    try #require(editor.diagnosticTip === tip)
    let body = try #require(tip.scroll.documentView as? NSTextView)
    #expect(tip.frame.height <= 220)
    let target = NSPoint(x: tip.frame.midX, y: tip.frame.midY)
    #expect(tip.hitTest(target)?.isDescendant(of: tip) == true)
    body.scrollRangeToVisible(NSRange(location: body.string.utf16.count, length: 0))
    #expect(tip.scroll.contentView.bounds.minY > 0)
    #expect(editor.diagnosticTip === tip)
    editor.trackSymbol(at: .zero, modifiers: [])
    #expect(editor.diagnosticTip == nil)
    await model.languageService.shutdown()
  }
}

@Test(arguments: [0, 17])
@MainActor func hoverFromOppositeEndOfWord(line: Int) throws {
  _ = NSApplication.shared
  let editor = TextEditor(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
  let scroll = NSScrollView(frame: editor.frame)
  scroll.documentView = editor
  defer { withExtendedLifetime(scroll) {} }
  editor.resizeText(to: 14)
  editor.string =
    String(repeating: "\n", count: line) + "validators.not_(validators.instance_of(bool))"
  editor.layoutManager?.ensureLayout(for: try #require(editor.textContainer))
  editor.presentHover(
    issue: nil, contents: [.markdown("Documentation")], point: editor.anchor(at: line + 25),
    pinned: false)
  let tip = try #require(editor.diagnosticTip)
  let below = line == 0
  try #require((tip.frame.minY > tip.sourceRect.maxY) == below)
  let start = NSPoint(
    x: editor.anchor(at: line + 16).x,
    y: below ? tip.sourceRect.maxY - 1 : tip.sourceRect.minY + 1)
  let target = NSPoint(x: tip.frame.minX + 10, y: below ? tip.frame.minY : tip.frame.maxY)
  for step in 0...40 {
    let fraction = CGFloat(step) / 40
    let point = NSPoint(
      x: start.x + (target.x - start.x) * fraction,
      y: start.y + (target.y - start.y) * fraction)
    try #require(tip.contains(point))
  }
}
