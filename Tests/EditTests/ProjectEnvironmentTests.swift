import Foundation
import LanguageServer
import PluginAPI
import Testing

@testable import edit

extension ProjectTests {
  @Test @MainActor func failedShellCanRetry() async throws {
    let shell = ShellEnvironment()
    shell.task = Task { throw EnvironmentFailure("Timed out · zsh") }
    await #expect(throws: EnvironmentFailure.self) { try await shell.variables() }
    #expect(shell.task == nil)
    shell.task = Task { ["PATH": "/terminal/bin"] }
    #expect(try await shell.variables()["PATH"] == "/terminal/bin")
    #expect(shell.task != nil)
  }

  @Test func shellEnvironmentOutput() async throws {
    defer { cleanup() }
    let env = try await EnvironmentProcess.read(
      URL(fileURLWithPath: "/bin/sh"),
      ["-c", "printf 'startup noise\\nmarker'; exec /usr/bin/env -0"],
      root: root, environment: ["PATH": "/usr/bin", "VALUE": "a=b\nc", "EMPTY": ""],
      permit: ProcessPermit(), marker: "marker")
    #expect(env["VALUE"] == "a=b\nc")
    #expect(env["EMPTY"] == "")
    #expect(env["PATH"] == "/usr/bin")
  }

  @Test func miseFallbacks() throws {
    defer { cleanup() }
    let data = Data(
      """
      {
        "elixir": [{"version":"1.19.5-otp-28","installed":false}],
        "erlang": [{"version":"28.5.0.2","installed":false}],
        "python": [{"version":"3.13","installed":true}],
        "node": [{"version":"20","installed":false},{"version":"22","installed":true}],
        "ruby": [{"version":"system","installed":false}]
      }
      """.utf8)
    let missing = try ProjectEnvironment.missingVersions(data)
    #expect(missing == ["elixir": "1.19.5-otp-28", "erlang": "28.5.0.2"])
    let result = ProjectEnvironment(
      root: root, mode: .automatic, inputs: .init([]), permit: ProcessPermit(),
      source: .mise, variables: [:], missing: missing)
    var context = ToolContext(root: root, environment: [:])
    #expect(result.warning(for: context) == nil)
    context.paths = ["elixir": "/opt/homebrew/bin/elixir", "erl": "/opt/homebrew/bin/erl"]
    let warning = try #require(result.warning(for: context))
    #expect(warning.contains("elixir@1.19.5-otp-28 is missing. Using /opt/homebrew/bin/elixir"))
    #expect(warning.contains("erlang@28.5.0.2 is missing. Using /opt/homebrew/bin/erl"))
    context.pins["elixir"] = context.paths["elixir"]
    context.paths["erl"] = "/custom/shims/erl"
    #expect(result.warning(for: context) == nil)
    context.paths["erl"] = root.path + "/bin/erl"
    #expect(result.warning(for: context) == nil)
  }

  @Test func asdfEnvironment() async throws {
    defer { cleanup() }
    _ = try fixture(".tool-versions", "nodejs ref:custom")
    let node = try fakeTool("data/shims/node")
    _ = try fakeTool("bin/node")
    _ = try fakeTool("bin/asdf")
    _ = try fakeTool("bin/mise")
    var context = ToolContext(
      root: root,
      environment: [
        "ASDF_DATA_DIR": root.path + "/data", "PATH": root.path + "/bin",
      ])
    let permit = ProcessPermit()
    await #expect(throws: EnvironmentFailure.self) {
      _ = try await ProjectEnvironment.resolve(context, permit: permit, cached: nil)
    }
    context.environment["PATH"] = root.path + "/bin:" + root.path + "/data/shims"
    let result = try await ProjectEnvironment.resolve(context, permit: permit, cached: nil)
    #expect(result.source == .asdf)
    context.environment = result.variables
    context.environmentSource = result.source.rawValue
    context.environmentStamp = result.inputs.stamp
    ToolProfile.builtin("javascript").configure(&context)
    #expect(context.paths["node"] == node.path)
    _ = try fixture(".node-version", "22")
    let changed = try await ProjectEnvironment.resolve(context, permit: permit, cached: result)
    #expect(changed.inputs.stamp != result.inputs.stamp)
    context.settings["environment"] = "Shell"
    let shell = try await ProjectEnvironment.resolve(context, permit: permit, cached: result)
    #expect(shell.source == .shell)
  }

  @Test func asdfInstallRefreshesTools() async throws {
    defer { cleanup() }
    let system = try fakeTool("bin/node")
    var context = ToolContext(
      root: root,
      environment: [
        "ASDF_DATA_DIR": root.path + "/data", "PATH": root.path + "/bin",
      ])
    context.settings["environment"] = "asdf"
    let permit = ProcessPermit()
    let profile = ToolProfile.builtin("javascript")
    await #expect(throws: EnvironmentFailure.self) {
      _ = try await ProjectEnvironment.resolve(context, permit: permit, cached: nil)
    }
    context.environmentError = "asdf shims not found"
    let unavailable = ToolSnapshot(context, profile: profile, environment: nil)
    _ = try fakeTool("data/shims/other")
    #expect(unavailable.changed)
    context.environmentError = nil
    let before = try await ProjectEnvironment.resolve(context, permit: permit, cached: nil)
    context.environment = before.variables
    context.environmentStamp = before.inputs.stamp
    profile.configure(&context)
    #expect(context.paths["node"] == system.path)
    let shim = try fakeTool("data/shims/node")
    // Also cover an installation between environment resolution and tool discovery.
    let snapshot = ToolSnapshot(context, profile: profile, environment: before)
    #expect(snapshot.changed)
    let after = try await ProjectEnvironment.resolve(context, permit: permit, cached: before)
    #expect(before.inputs != after.inputs)
    context.environment = after.variables
    profile.configure(&context)
    #expect(context.paths["node"] == shim.path)
    #expect(!ToolSnapshot(context, profile: profile, environment: after).changed)
  }

  @Test func miseInstallRefreshesEnvironment() async throws {
    defer { cleanup() }
    let mise = try fakeTool("bin/mise")
    let index = "data/installs/.mise-installs.toml"
    _ = try fakeTool("data/shims/elixir")
    _ = try fixture("mise.toml", "[tools]\nelixir = \"1.19\"")
    try Data(
      """
      #!/bin/sh
      if [ "$1" = ls ]; then
        if [ -f "\(index)" ]; then echo '{}'; else echo '{"elixir":[{"version":"1.19","installed":false}]}'; fi
        exit 0
      fi
      echo ran >> runs
      if [ -f "\(index)" ]; then export PATH="$PWD/runtime:$PATH"; fi
      shift 2
      exec "$@"
      """.utf8
    ).write(to: mise)
    let context = ToolContext(
      root: root,
      environment: [
        "MISE_DATA_DIR": root.path + "/data", "PATH": root.path + "/bin",
      ])
    let permit = ProcessPermit()
    let before = try await ProjectEnvironment.resolve(context, permit: permit, cached: nil)
    #expect(before.missing["elixir"] == "1.19")
    let snapshot = ToolSnapshot(context, profile: .builtin("elixir"), environment: before)
    #expect(!snapshot.changed)
    _ = try fixture(index)
    #expect(snapshot.changed)
    let after = try await ProjectEnvironment.resolve(context, permit: permit, cached: before)
    #expect(after.missing.isEmpty)
    #expect(after.variables["PATH"]?.hasPrefix(root.path + "/runtime:") == true)
    _ = try await ProjectEnvironment.resolve(context, permit: permit, cached: after)
    #expect(
      try String(contentsOf: root.appendingPathComponent("runs"), encoding: .utf8) == "ran\nran\n")
  }

  @Test @MainActor func trustedMiseEnvironment() async throws {
    defer { cleanup() }
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    prefs.set([root.path + "/bin"], forKey: "toolDirectories")
    let model = Workspace(root: root, preferences: prefs)
    let mise = try fakeTool("bin/mise")
    let mix = try fakeTool("runtime/mix")
    let external = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: external, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: external) }
    try FileManager.default.copyItem(at: mix, to: external.appendingPathComponent("erl"))
    _ = try fixture("mise.toml", "[tools]\nelixir = {version = 'latest'}")
    _ = try fixture("mix.exs", "apps_path: \"apps\"")
    _ = try fixture("apps/example/mix.exs")
    try Data(
      """
      #!/bin/sh
      if [ "$*" = "ls --current --no-global --offline --json" ]; then
        if [ -f .env ]; then echo '{}'; exit 0; fi
        echo '{"erlang":[{"version":"28.5","installed":false}]}'
        exit 0
      fi
      [ "$*" = "exec -- /usr/bin/env -0" ] || exit 1
      [ "$MISE_AUTO_INSTALL:$MISE_EXEC_AUTO_INSTALL" = "0:0" ] || exit 2
      echo ran >> runs
      export PATH="$PWD/runtime:\(external.path):$PATH" TEST_SETTING="example=value"
      shift 2
      exec "$@"
      """.utf8
    ).write(to: mise)
    let runs = root.appendingPathComponent("runs")
    model.languageService.registry.select("", language: "elixir")
    model.open(try fixture("apps/example/a.ex"))
    await model.toolTask?.value
    #expect(!FileManager.default.fileExists(atPath: runs.path))
    model.trustProject()
    await model.toolTask?.value
    #expect(model.tools?.environmentError == nil)
    #expect(model.tools?.environmentSource == "mise")
    #expect(model.tools?.paths["mix"] == mix.path)
    #expect(model.tools?.environmentWarning?.contains("erlang@28.5") == true)
    #expect(model.tools?.summary.contains(external.path + "/erl") == true)
    #expect(model.tools?.environment["TEST_SETTING"] == "example=value")
    #expect(model.tools?.summary.contains("example=value") == false)
    let custom = try fakeTool("runtime/custom-format")
    try Data("#!/bin/sh\nprintf '%s' \"$TEST_SETTING\"\n".utf8).write(to: custom)
    model.formatters?.store(
      .init(
        id: "fixture", name: "Fixture", language: "elixir",
        executable: "custom-format", arguments: []))
    guard case .cli(let selected) = model.formatter else {
      Issue.record("Missing project formatter")
      return
    }
    #expect(selected.executable == custom.path)
    let request = FormattingRequest(
      source: "", file: file, project: root, selection: nil,
      options: .init(tabSize: 2, insertSpaces: true))
    let tools = try #require(model.tools)
    let output = try await request.run(
      selected, permit: model.toolPermit, environment: tools.environment, cwd: tools.root)
    #expect(output == "example=value")
    model.open(try fixture("apps/example/b.ex"))
    await model.toolTask?.value
    #expect(try String(contentsOf: runs, encoding: .utf8) == "ran\n")
    _ = try fixture(".env", "A=1")
    model.checkTools()
    await model.toolTask?.value
    await model.toolTask?.value
    #expect(try String(contentsOf: runs, encoding: .utf8) == "ran\nran\n")
    #expect(model.tools?.environmentWarning == nil)
    try Data("#!/bin/sh\nexit 9\n".utf8).write(to: mise)
    model.updateTools()
    await model.toolTask?.value
    #expect(model.tools?.environmentError?.contains("exited 9") == true)
    #expect(model.formatter == nil)
    model.toolSettings?["environment"] = "Shell"
    model.updateTools()
    await model.toolTask?.value
    #expect(model.tools?.environmentError == nil)
    #expect(model.tools?.environment["TEST_SETTING"] == nil)
    #expect(model.tools?.environmentWarning == nil)
  }
}
