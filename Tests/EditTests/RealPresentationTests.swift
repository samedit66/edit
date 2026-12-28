import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

// Opt-in tests against disposable source checkouts. Expert can warm its
// project engine well after the LSP initialize response.
extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_PRESENTATION_PROJECTS"] != nil),
    arguments: [
      "ty:coloredstrings", "ty:httpx", "basedpyright-langserver:coloredstrings",
      "pylsp:coloredstrings", "ruff:coloredstrings", "expert:jason", "expert:decimal",
    ])
  @MainActor func realPresentation(_ scenario: String) async throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let env = ProcessInfo.processInfo.environment
    let pair = scenario.split(separator: ":").map(String.init)
    let name = pair[0]
    let ex = name == "expert"
    let path = try #require(env["EDIT_PRESENTATION_PROJECTS"])
    let sourceRoot = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(
      pair[1], isDirectory: true)
    let project = root.appendingPathComponent("checkout", isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(
      at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
    for url in try fm.contentsOfDirectory(
      at: sourceRoot, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    {
      try fm.copyItem(at: url, to: project.appendingPathComponent(url.lastPathComponent))
    }
    let names = [
      "jason": "lib/jason.ex", "decimal": "lib/decimal.ex", "httpx": "httpx/_urls.py",
      "coloredstrings": "src/coloredstrings/logger.py",
    ]
    let file = project.appendingPathComponent(try #require(names[pair[1]]))
    let original = try String(contentsOf: file, encoding: .utf8)
    let other = project.appendingPathComponent("also_bad.py")
    if !ex {
      try Data("other: int = 'bad'\n".utf8).write(to: other)
    }
    let base =
      ex
      ? original
      : ("def total(price: int, discount: int) -> int:\n    return price - discount\n\nanswer = total(24, 2)\n"
        + original)
    var draft =
      ex
      ? (original + "\ndefmodule Broken do\n  def invalid(, do: 1\nend\n")
      : ("wrong: int = 'oops'\nprint(missing_name)\n" + base)
    let future = "from __future__ import annotations\n"
    if original.hasPrefix(future) {
      draft = future + draft.replacingOccurrences(of: future, with: "")
    }
    try Data(draft.utf8).write(to: file)
    let model = Workspace(
      root: project, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    let service = model.languageService

    let exe = try #require(
      LanguageServerRegistry.executable(
        ex ? env["EDIT_EXPERT"] ?? name : name == "pylsp" ? env["EDIT_FORMAT_PYLSP"] ?? name : name)
    )
    let language = ex ? "elixir" : "python"
    service.registry.store(
      LanguageServerProvider(
        id: name, name: name, languageID: language, executable: exe.path,
        arguments: ["ty", "ruff"].contains(name) ? ["server"] : name == "pylsp" ? [] : ["--stdio"]))
    model.trustProject()
    service.registry.select(name, language: language)
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 800, 540), styleMask: .titled, backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    window.contentView = scroll
    editor.isVerticallyResizable = true
    editor.setFrameSize(scroll.contentSize)
    editor.textContainer?.widthTracksTextView = true
    scroll.documentView = editor
    editor.watchViewport(scroll.contentView)
    model.open(file, at: Position(line: 1, column: 1))
    for _ in 0..<600 where !service.ready { try await Task.sleep(for: .milliseconds(20)) }
    try #require(
      service.ready, "\(service.status)")
    let caps = service.capabilities
    func ready() -> Bool {
      !editor.diagnostics.isEmpty && (caps.semanticTokens == nil || !editor.semanticTokens.isEmpty)
        && (!caps.inlayHints || !editor.inlays.items.isEmpty)
        && (name != "ty" || !service.problems.items(other, language: "python").isEmpty)
    }
    for _ in 0..<400 where !ready() { try await Task.sleep(for: .milliseconds(40)) }
    print(
      "REAL8", scenario, "diagnostics", editor.diagnostics.count, "other",
      service.problems.items(other, language: "python").count, "tokens",
      editor.semanticTokens.count, "hints", editor.inlays.items.count, "project error",
      service.projectError ?? "-")
    #expect(!editor.diagnostics.isEmpty)
    if name == "ty" {
      #expect(!service.problems.items(other, language: "python").isEmpty)
    }
    if name == "ty" || name == "basedpyright-langserver" {
      #expect(!editor.semanticTokens.isEmpty)
      #expect(!editor.inlays.items.isEmpty)
      #expect(editor.inlays.items.contains { $0.hint.kind == 1 })
      #expect(editor.inlays.items.contains { $0.hint.kind == 2 })
      #expect(!editor.inlays.boxes(editor).isEmpty)
    } else {
      #expect(editor.semanticTokens.isEmpty && editor.inlays.items.isEmpty)
    }
    #expect(model.filteredProblems.contains { $0.url == file })
    for theme in Theme.allCases { editor.apply(theme) }
    #expect(editor.string.utf8.elementsEqual(draft.utf8) && !model.dirty)
    if name == "ty" {
      let row = try #require(model.filteredProblems.first { $0.url == other })
      model.visitProblem(row)
      #expect(model.document?.url == other)
      model.goBack()
      #expect(model.document?.url == file)
    }
    editor.string = original
    editor.didChangeText()
    model.save()
    if ex {
      for _ in 0..<120 {
        if let values = try? await service.workspaceSymbols(pair[1].capitalized), !values.isEmpty {
          break
        }
        try await Task.sleep(for: .milliseconds(120))
      }
      let symbols = try await service.documentSymbols()
      #expect(!symbols.isEmpty)
      #expect(editor.diagnostics.isEmpty)
      print("REAL8", scenario, "symbols", symbols.count)
    } else {
      for _ in 0..<100 where editor.inlays.window == nil && caps.inlayHints {
        try await Task.sleep(for: .milliseconds(20))
      }
      try await Task.sleep(for: .milliseconds(800))
    }
    #expect(!editor.diagnostics.contains { $0.message.contains("missing_name") })
    #expect(try String(contentsOf: file, encoding: .utf8) == original)
    service.select(nil)
    #expect(
      editor.diagnostics.isEmpty && editor.semanticTokens.isEmpty && editor.inlays.items.isEmpty
        && service.problems.totals.total == 0)
    await service.shutdown()
  }
}
