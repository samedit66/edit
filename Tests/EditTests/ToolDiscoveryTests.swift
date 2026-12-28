import Foundation
import Testing

@testable import edit

extension ProjectTests {
  func fixture(_ path: String, _ text: String = "") throws -> URL {
    let url = root.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
    return url
  }
  func fakeTool(_ path: String) throws -> URL {
    let url = try fixture(path, "#!/bin/sh\nexit 0\n")
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
  }
  @Test func localPythonTools() throws {
    defer { cleanup() }
    _ = try fixture(".venv/pyvenv.cfg", "home = /usr/bin")
    let py = root.appendingPathComponent(".venv/bin/python")
    try FileManager.default.createDirectory(
      at: py.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      atPath: py.path, withDestinationPath: "/usr/bin/python3")
    let ruff = try fakeTool(".venv/bin/ruff")
    var context = ToolContext(
      root: root,
      environment: [
        "PATH": "/foreign/bin:/usr/bin", "VIRTUAL_ENV": "/foreign", "PYTHONHOME": "wrong",
      ])
    context.python(pin: nil)
    context.discover("ruff")
    #expect(context.paths["python"] == py.path)
    #expect(context.paths["ruff"] == ruff.path)
    #expect(context.environment["VIRTUAL_ENV"] == root.path + "/.venv")
    #expect(context.environment["PYTHONHOME"] == nil)
    #expect(context.environment["PATH"]?.contains("foreign") == false)
  }
  @Test func brokenPythonPin() throws {
    defer { cleanup() }
    _ = try fixture(".env", "secret")
    _ = try fakeTool(".venv/bin/python")
    var context = ToolContext(root: root, environment: [:])
    context.python(pin: "/missing/python")
    #expect(context.paths["python"] == "/missing/python")
    #expect(!context.notes.isEmpty)
    #expect(context.environment["VIRTUAL_ENV"] == nil)
    #expect(context.choices["python"]?.contains(root.path + "/.venv/bin/python") == false)
  }
  @Test func pythonConfigOnly() throws {
    defer { cleanup() }
    _ = try fixture("pyproject.toml", "[project]")
    _ = try fixture("notes/pyproject.toml", "[tool.ruff]")
    #expect(ToolRoot.find(file, workspace: root, language: "python").package.path == root.path)
  }
}
extension ProjectTests {
  @Test @MainActor func pinnedServerOptions() throws {
    defer { cleanup() }
    let defaults = UserDefaults(suiteName: root.lastPathComponent)!
    defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: defaults)
    model.open(try fixture("main.py"))
    model.toolSettings?.pin("python", "/usr/bin/python3")
    model.updateTools()
    let options = try #require(model.tools?.options)
    let json = try #require(JSONSerialization.jsonObject(with: options) as? [String: Any])
    #expect(json["diagnosticMode"] as? String == "workspace")
    #expect(
      (json["configuration"] as? [String: [String: String]])?["environment"]?["python"]
        == "/usr/bin/python3")
    #expect(!model.languageService.needsShutdown)
  }
}
