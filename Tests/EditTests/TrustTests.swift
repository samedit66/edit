import AppKit
import LanguageServer
import Testing

@testable import edit

extension ProjectTests {
  @Test @MainActor func trustScope() throws {
    defer { cleanup() }
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    #expect(model.toolPermit == nil)
    model.trustProject()
    let old = try #require(model.toolPermit)
    let second = Workspace(root: root, preferences: prefs)
    #expect(second.trust.permit == nil)
    model.trustProject(remember: true)
    second.trust.open(root)
    #expect(second.trust.permit != nil)
    second.trust.forget(try #require(second.trust.identity).path)
    #expect(model.toolPermit == nil && second.trust.permit == nil)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
    #expect(throws: CancellationError.self) { try old.run(process) }
  }
  @Test func scopedSearch() throws {
    defer { cleanup() }
    let dirs = Executable.directories(":/one:relative:/one:/two", extra: ["/first"])
    #expect(Array(dirs.prefix(3)) == ["/first", "/one", "/two"])
    #expect(Executable.candidates("../cat").isEmpty)
    #expect(!root.deletingLastPathComponent().isInside(root))
  }
}
extension ProjectTests {
  @Test @MainActor func restrictedLaunchesNothing() async throws {
    defer { cleanup() }
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: prefs)
    let marker = root.appendingPathComponent("ran")
    model.languageService.registry.store(
      .init(
        id: "probe", name: "probe", languageID: "python", executable: "/usr/bin/touch",
        arguments: [marker.path]))
    model.languageService.registry.select("probe", language: "python")
    let py = root.appendingPathComponent("test.py")
    try Data("x=1".utf8).write(to: py)
    model.open(py)
    model.formatters?.store(
      .init(
        id: "test", name: "Test", language: "python", executable: "/usr/bin/touch",
        arguments: [marker.path], selectionArguments: []))
    model.formatters?.onSave = true
    model.saveExplicitly()
    model.languageService.restart()
    #expect(!model.canFormat())
    #expect(!model.languageService.needsShutdown)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
  }
}
extension ProjectTests {
  @Test func formatterInheritance() {
    defer { cleanup() }
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let global = FormatterRegistry(preferences: prefs, language: "python")
    let project = ToolSettings(defaults: prefs, workspace: root, language: "python", folder: root)
    var package = project
    package.folder = file.deletingLastPathComponent()
    let local = FormatterRegistry(preferences: prefs, language: "python", settings: package)
    global.choice = "server"
    project["formatter"] = "none"
    local.choice = "auto"
    #expect(local.choice == "auto")
    #expect(global.choice == "server")
    package["formatter"] = nil
    #expect(local.choice == "none")
    project["formatter"] = nil
    #expect(local.choice == "server")
  }

  @Test func projectPins() throws {
    defer { cleanup() }
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let project = ToolSettings(defaults: prefs, workspace: root, language: "python", folder: root)
    var child = project
    child.folder = file.deletingLastPathComponent()
    project.pin("python", file.path)
    #expect(project["python"] == "notes/server.txt")
    #expect(child.path("python") == file.path)
    child.pin("python", "/missing/python")
    #expect(child.path("python") == "/missing/python")
    #expect(project.path("python") == file.path)
    child.pin("python", nil)
    #expect(child.path("python") == file.path)
  }
}
extension ProjectTests {
  @Test(arguments: [
    "python": "pyproject.toml", "rust": "Cargo.toml", "swift": "Package.swift", "elixir": "mix.exs",
    "javascript": "package.json", "typescript": "tsconfig.json", "eiffel": "app.ecf",
  ])
  func languageRoots(_ item: (key: String, value: String)) throws {
    defer { cleanup() }
    let dir = file.deletingLastPathComponent()
    try Data().write(to: dir.appendingPathComponent(item.value))
    #expect(ToolRoot.find(file, workspace: root, language: item.key).package.path == dir.path)
  }
  @Test func rootBoundary() throws {
    defer { cleanup() }
    try Data().write(to: root.appendingPathComponent("package.json"))
    try Data().write(to: file.deletingLastPathComponent().appendingPathComponent(".git"))
    #expect(ToolRoot.find(file, workspace: root, language: "javascript").ancestors.count == 1)
    #expect(
      ToolRoot.documentID("typescript", file: file.appendingPathExtension("tsx"))
        == "typescriptreact")
    #expect(
      ExtensionRegistry.builtins.resolve(file.appendingPathExtension("rs"))?.manifest.id == "rust")
  }
}
extension ProjectTests {
  @Test func revokeRunningTool() async throws {
    defer { cleanup() }
    let permit = ProcessPermit()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sleep")
    process.arguments = ["30"]
    try permit.run(process)
    permit.revoke()
    for _ in 0..<100 where process.isRunning { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!process.isRunning)
  }
  @Test func versionWithInheritedPipe() async throws {
    defer { cleanup() }
    let context = ToolContext(root: root, environment: [:])
    // The helper inherits the output pipe and outlives the version command.
    let version = await ToolProbe.version(
      "/bin/sh", arguments: ["-c", "/bin/sleep 1 & echo 'release 1'"],
      context: context, permit: ProcessPermit())
    #expect(version == "release 1")
  }
  @Test func checkVersionAndReplacement() async throws {
    defer { cleanup() }
    let tool = try fixture("test-tool", "#!/bin/sh\necho 'release 1'\n")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
    let before = ToolSnapshot.fingerprint([tool.path])
    let permit = ProcessPermit()
    let context = ToolContext(root: root, environment: [:])
    #expect(
      await ToolProbe.version(tool.path, arguments: [], context: context, permit: permit)
        == "release 1")
    try Data().write(to: tool, options: .atomic)
    #expect(before != ToolSnapshot.fingerprint([tool.path]))
  }
}
