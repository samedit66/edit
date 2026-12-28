import Foundation
import Testing

@testable import edit

extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_TOOLS"] == "1"),
    arguments: ["swift", "e"])
  @MainActor func realToolServer(_ ext: String) async throws {
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    model.open(
      try fixture("example." + ext, ext == "swift" ? "let value = 2\n" : "class EXAMPLE end\n"))
    await model.toolTask?.value
    let service = model.languageService
    #expect(!service.needsShutdown)
    model.trustProject()
    for _ in 0..<220
    where !service.ready && service.state != .stopped && service.state != .unavailable {
      try await Task.sleep(for: .milliseconds(50))
    }
    try await Task.sleep(for: .milliseconds(300))
    let ready = service.ready
    #expect(ready, "\(service.status)")
    await service.shutdown()
  }
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_TOOLS"] == "1"),
    arguments: ["swift", "ex", "rs", "py"])
  @MainActor func realToolFormat(_ ext: String) async throws {
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    let examples = ["ex": "x=1", "rs": "fn main(){let x=1;}", "swift": "let x=1", "py": "x=1"]
    if ext == "rs" {
      _ = try fixture("Cargo.toml", "[package]\nname = 'demo'\nversion = '0.1.0'\nedition = '2021'")
    }
    model.open(try fixture("sample." + ext, examples[ext]!))
    await model.toolTask?.value
    model.toolSettings?["server"] = ""
    model.updateTools()
    await model.toolTask?.value
    model.trustProject()
    #expect(try await model.formatDocument())
    #expect(model.editor.string.contains("x = 1"))
    await model.languageService.shutdown()
  }
  @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_TY"] == "1"))
  @MainActor func switchPythonEnvironment() async throws {
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    let file = try fixture(
      "main.py", "import fixture_only_module\nprint(fixture_only_module.answer)\n")
    let version = try await Task.detached { [root] in
      let setup = Process()
      setup.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
      setup.currentDirectoryURL = root
      setup.arguments = [
        "-I", "-c",
        "import venv, sys; venv.create('.venv',with_pip=False); venv.create('other',with_pip=False); print('python%d.%d' % sys.version_info[:2])",
      ]
      let pipe = Pipe()
      setup.standardOutput = pipe
      try setup.run()
      setup.waitUntilExit()
      try #require(setup.terminationStatus == 0)
      return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    }.value
    _ = try fixture(
      ".venv/lib/" + version + "/site-packages/fixture_only_module.py", "answer = 42\n")
    model.open(file)
    await model.toolTask?.value
    model.trustProject()
    let service = model.languageService
    for _ in 0..<120 where !service.ready { try await Task.sleep(for: .milliseconds(50)) }
    #expect(service.ready)
    try await Task.sleep(for: .milliseconds(600))
    #expect(model.editor.diagnostics.isEmpty)
    model.toolSettings?.pin("python", root.path + "/other/bin/python")
    model.updateTools()
    await model.toolTask?.value
    for _ in 0..<120 where model.editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(model.editor.diagnostics.contains { $0.message.contains("unresolved-import") })
    await service.shutdown()
  }
}
