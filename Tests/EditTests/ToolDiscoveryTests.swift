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
  @Test func toolSettingScope() throws {
    defer { cleanup() }
    let defaults = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
    var settings = ToolSettings(
      defaults: defaults, workspace: URL(fileURLWithPath: root.path, isDirectory: false),
      language: "python", folder: URL(fileURLWithPath: root.path, isDirectory: true))
    #expect(settings.isWorkspace)
    #expect(settings.inheritedLabel("server", value: "ty") == "Use Global Setting")
    settings.folder = root.appendingPathComponent("api")
    #expect(!settings.isWorkspace)
    #expect(settings.inheritedLabel("server", value: "ty") == "Inherit · ty")
    settings["server"] = ""
    #expect(settings.inheritedLabel("server", value: "None") == "Inherit")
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
  @Test @MainActor func pinnedServerOptions() async throws {
    defer { cleanup() }
    let defaults = UserDefaults(suiteName: root.lastPathComponent)!
    defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: defaults)
    model.open(try fixture("main.py"))
    await model.toolTask?.value
    let service = model.languageService
    #expect(service.configuredServer?.id == "python.basedpyright")
    #expect(service.configuredServer?.arguments == ["--stdio"])
    service.select("python.ty")
    #expect(service.configuredServer?.executable == "ty")
    model.toolSettings?.pin("python", "/usr/bin/python3")
    model.updateTools()
    await model.toolTask?.value
    #expect(model.tools?.serverOptions["python.basedpyright"] == nil)
    let options = try #require(model.tools?.serverOptions["python.ty"])
    let json = try #require(JSONSerialization.jsonObject(with: options) as? [String: Any])
    #expect(json["diagnosticMode"] as? String == "workspace")
    #expect(
      (json["configuration"] as? [String: [String: String]])?["environment"]?["python"]
        == "/usr/bin/python3")
    #expect(!model.languageService.needsShutdown)
  }
}
extension ProjectTests {
  @Test @MainActor func builtinsByLanguage() async throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    for (ext, name) in [
      "py": "basedpyright-langserver", "ex": "expert", "js": "typescript-language-server",
      "tsx": "typescript-language-server", "swift": "sourcekit-lsp", "rs": "rust-analyzer",
      "e": "gelsp",
    ] {
      model.open(try fixture("sample." + ext))
      await model.toolTask?.value
      #expect(model.languageService.servers.first?.executable == name)
      #expect(model.tools?.choices[name] != nil)
      #expect(!model.languageService.needsShutdown)
    }
  }
  @Test @MainActor func nodeAndRustTools() async throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    _ = try fixture("package.json", "{}")
    let bin = try fakeTool("node_modules/.bin/prettier")
    let sdk = try fixture("node_modules/typescript/lib/tsserver.js")
    model.open(try fixture("index.ts"))
    await model.toolTask?.value
    #expect(model.tools?.paths["prettier"] == bin.path)
    #expect(model.tools?.paths["TypeScript SDK"] == sdk.path)
    _ = try fixture("Cargo.toml", "[package]\nedition = \"2021\"")
    model.open(try fixture("main.rs"))
    await model.toolTask?.value
    #expect(model.tools?.arguments["rustfmt"]?.last == "2021")
  }
  @Test @MainActor func rustProjectDetection() async throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    var previous: ToolContext?
    for name in ["first.rs", "second.rs"] {
      let file = try fixture("single/" + name)
      model.open(file)
      await model.toolTask?.value
      let tools = try #require(model.tools)
      #expect(tools.detachedFiles?.section == "rust-analyzer")
      if let previous { #expect(previous.matches(tools, server: "rust-analyzer")) }
      previous = tools
    }
    for marker in ["Cargo.toml", "rust-project.json"] {
      let folder = marker + "-project/"
      _ = try fixture(folder + marker)
      model.open(try fixture(folder + "src/main.rs"))
      await model.toolTask?.value
      let tools = try #require(model.tools)
      #expect(tools.detected?.marker == marker)
      #expect(tools.detachedFiles == nil)
      #expect(previous?.matches(tools, server: "rust-analyzer") == false)
    }
  }
  @Test @MainActor func eiffelConfiguration() async throws {
    defer { cleanup() }
    let defaults = UserDefaults(suiteName: root.lastPathComponent)!
    defer { defaults.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: defaults)
    let a = try fixture("a.ecf", "<system><target name=\"test\"/><target name=\"app\"/></system>")
    let b = try fixture("b.ecf", "<!DOCTYPE system><system/>")
    model.open(try fixture("main.e"))
    await model.toolTask?.value
    #expect(model.tools?.blocked != nil)
    model.toolSettings?.pin("ECF", a.path)
    model.toolSettings?["Target"] = "test"
    model.updateTools()
    await model.toolTask?.value
    #expect(model.tools?.configuration["gobo-eiffel.workspaceEcfTarget"] == "test")
    model.toolSettings?.pin("ECF", b.path)
    model.updateTools()
    await model.toolTask?.value
    #expect(model.tools?.blocked != nil)
  }
}
extension ProjectTests {
  @Test func managedPython() throws {
    defer { cleanup() }
    let py = try fakeTool("versions/3.11.4/bin/python3")
    _ = try fakeTool("versions/3.13.4/bin/python3")
    _ = try fixture(".python-version", "3.11\n")
    var context = ToolContext(root: root, environment: ["PYENV_ROOT": root.path])
    context.python(pin: nil)
    #expect(context.paths["python"] == py.path)
  }
}
extension ProjectTests {
  @Test @MainActor func sharedWorkspace() async throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    _ = try fixture(
      "pyproject.toml", "[tool.uv.workspace]\nmembers = [\"apps/*\"]\nexclude = [\"apps/lib\"]")
    _ = try fixture(".venv/pyvenv.cfg", "home = /usr/bin")
    let python = try fakeTool(".venv/bin/python")
    for package in ["api", "lib"] {
      _ = try fixture("apps/" + package + "/pyproject.toml", "[project]")
      model.open(try fixture("apps/" + package + "/src/main.py"))
      await model.toolTask?.value
      #expect((model.tools?.root.path == root.path) == (package == "api"))
      #expect((model.tools?.paths["python"] == python.path) == (package == "api"))
    }
    _ = try fixture("mix.exs", "[apps_path: \"apps\"]")
    _ = try fixture("apps/api/mix.exs")
    model.open(try fixture("apps/api/lib.ex"))
    await model.toolTask?.value
    #expect(model.tools?.root.path == root.path)
    _ = try fixture(
      "Cargo.toml", "[workspace]\nmembers = ['apps/*']\n[workspace.package]\nedition = '2024'")
    _ = try fixture("apps/api/Cargo.toml", "[package]\nedition.workspace = true")
    model.open(try fixture("apps/api/src/main.rs"))
    await model.toolTask?.value
    #expect(model.tools?.arguments["rustfmt"]?.last == "2024")
    #expect(model.tools?.root.path == root.path)
    _ = try fixture("package.json", #"{"workspaces":["apps/*"]}"#)
    _ = try fixture("apps/api/package.json", "{}")
    model.open(try fixture("apps/api/index.ts"))
    await model.toolTask?.value
    #expect(model.tools?.root.path == root.path)
    #expect(model.root == root)
  }
}
extension ProjectTests {
  @Test @MainActor func refreshCreatedEnvironment() async throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    model.open(try fixture("app.py"))
    await model.toolTask?.value
    await model.toolTask?.value
    _ = try fixture(".venv/pyvenv.cfg", "home = /usr/bin")
    let python = try fakeTool(".venv/bin/python")
    model.checkTools()
    await model.toolTask?.value
    await model.toolTask?.value
    #expect(model.tools?.paths["python"] == python.path)
    model.updateTools()
    await model.toolTask?.value
    model.open(try fixture("index.ts"))
    await model.toolTask?.value
    await model.toolTask?.value
    #expect(model.tools?.choices["python"] == nil)
    #expect(model.tools?.choices["node"] != nil)
  }
}
extension ProjectTests {
  @Test func skipIncompatiblePython() throws {
    defer { cleanup() }
    _ = try fixture("pyproject.toml", "[project]\nrequires-python = '>=3.12,<3.14'")
    _ = try fixture(".venv/pyvenv.cfg", "version = 3.11.2")
    let old = try fakeTool(".venv/bin/python")
    let python = try fakeTool("versions/3.13.4/bin/python3")
    var context = ToolContext(
      root: root,
      environment: ["PYENV_ROOT": root.path, "PATH": python.deletingLastPathComponent().path])
    context.python(pin: nil)
    #expect(context.paths["python"] == python.path)
    #expect(context.choices["python"]?.contains(old.path) == true)
    #expect(context.notes.contains { $0.contains("Skipped incompatible") })
  }
}
