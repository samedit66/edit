import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

// Opt-in tests against disposable source checkouts. Expert can warm its
// project engine well after the LSP initialize response.
extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_FORMAT_PROJECTS"] != nil),
    arguments: [
      "ty:ruff", "basedpyright-langserver:ruff", "ty:black", "ty:blue", "pylsp", "expert", "ruff",
    ])
  @MainActor func realFormatting(_ scenario: String) async throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let env = ProcessInfo.processInfo.environment
    let pair = scenario.split(separator: ":").map(String.init)
    let name = pair[0]
    let ex = name == "expert"
    let path = try #require(env["EDIT_FORMAT_PROJECTS"])
    let sourceRoot = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(
      ex ? "jason" : "coloredstrings", isDirectory: true)
    let project = root.appendingPathComponent("checkout", isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(
      at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
    for url in try fm.contentsOfDirectory(
      at: sourceRoot, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    {
      try fm.copyItem(at: url, to: project.appendingPathComponent(url.lastPathComponent))
    }
    let file = project.appendingPathComponent(ex ? "lib/jason.ex" : "src/coloredstrings/logger.py")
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
    model.open(file)
    for _ in 0..<600 where !service.ready { try await Task.sleep(for: .milliseconds(20)) }
    try #require(
      service.ready, "\(service.status)")
    let registry = try #require(model.formatters)
    registry.choice = pair.count == 2 ? pair[1] : "server"
    print(
      "REAL7", scenario, "server full/range", service.capabilities.formatting,
      service.capabilities.rangeFormatting)
    try #require(model.canFormat())
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 500, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = model.editor
    if ex {
      for _ in 0..<45 {
        if let values = try? await service.workspaceSymbols("Jason"), !values.isEmpty { break }
        try await Task.sleep(for: .milliseconds(500))
      }
    }
    let pattern =
      ex ? "Enum.into(opts, %{escape: :json, maps: :naive})" : "_sb = style_builder.StyleBuilder()"
    let ugly =
      ex ? "Enum.into( opts,%{escape: :json,maps: :naive} )" : "_sb=  style_builder.StyleBuilder()"
    let draft = model.editor.string.replacingOccurrences(of: pattern, with: ugly)
      .replacingOccurrences(of: "rgb(100, 200, 200)", with: "rgb(100,200,200)")
    try #require(draft.contains(ugly))
    model.editor.string = draft
    model.editor.didChangeText()
    let selection = (draft as NSString).range(of: ugly)
    model.editor.setSelectedRange(selection)
    if model.canFormat(selection: true) {
      try #require(try await model.formatDocument(selection: true))
      #expect(model.editor.string.contains(pattern))
      if !ex { #expect(model.editor.string.contains("rgb(100,200,200)")) }
      window.undoManager?.undo()
      #expect(model.editor.string == draft && model.editor.selectedRange() == selection)
      print("REAL7", scenario, "range + undo")
    }
    var changed = try await model.formatDocument()
    if ex {
      for _ in 0..<24 where !changed {
        try await Task.sleep(for: .milliseconds(500))
        changed = try await model.formatDocument()
      }
    }
    try #require(changed)
    let formatted = model.editor.string
    #expect(formatted.contains(pattern))
    #expect(try await !model.formatDocument())
    window.undoManager?.undo()
    #expect(model.editor.string == draft)
    window.undoManager?.redo()
    #expect(model.editor.string == formatted)
    model.save()
    await service.shutdown()
    #expect(try String(contentsOf: file, encoding: .utf8) == formatted)
    func run(_ args: [String]) async throws {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      process.arguments = args
      process.currentDirectoryURL = project
      var environment = env
      environment["MIX_ENV"] = "test"
      environment["PYTHONPATH"] = project.appendingPathComponent("src").path
      process.environment = environment
      try process.run()
      await Task.detached { process.waitUntilExit() }.value
      try #require(process.terminationStatus == 0)
    }
    let direct: [String]
    switch pair.last {
    case "expert": direct = ["mix", "format"]
    case "ruff": direct = ["ruff", "format"]
    case "pylsp":
      direct = [
        exe.deletingLastPathComponent().appendingPathComponent("autopep8").path, "--in-place",
      ]
    default: direct = [pair[1], "--quiet"]
    }
    try Data(draft.utf8).write(to: file)
    try await run(direct + [file.path])
    let actual = try String(contentsOf: file, encoding: .utf8)
    if actual != formatted {
      print("REAL7", scenario, "mismatch", actual.utf8.count, formatted.utf8.count)
      Issue.record("Direct formatter differs from edit for \(scenario)")
    }
    try Data(formatted.utf8).write(to: file)
    if let python = env["EDIT_REFACTOR_PYTHON"] {
      try await run(ex ? ["mix", "test"] : [python, "-m", "pytest", "-q"])
    }
    print("REAL7", scenario, "finished")
  }
}
