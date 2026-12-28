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
    model.languageService.registry.select("python.ty", language: "python")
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

extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_SERVERS"] == "1"),
    arguments: ["js", "ts", "rs", "swift"])
  @MainActor func realLanguageFeatures(_ ext: String) async throws {
    let prefs = UserDefaults(suiteName: root.lastPathComponent)!
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let env = ProcessInfo.processInfo.environment
    let model = Workspace(root: root, preferences: prefs)
    var body = ""
    var path = "demo." + ext
    switch ext {
    case "js", "ts":
      _ = try fixture("package.json", "{\"private\":true}")
      _ = try fixture(
        ext + "config.json",
        "{\"compilerOptions\":{\"allowJs\":true,\"checkJs\":true,\"strict\":true,\"noEmit\":true}}")
      if let modules = env["EDIT_NODE_MODULES"] {
        try FileManager.default.copyItem(
          at: URL(fileURLWithPath: modules), to: root.appendingPathComponent("node_modules"))
      }
      body =
        ext == "js"
        ? "function doubleIt(value) { return value * 2; }\nconst answer = doubleIt(21);\n"
        : "function doubleIt(value: number): number { return value * 2; }\nconst answer = doubleIt(21);\n"
    case "rs":
      if let analyzer = env["EDIT_RUST_ANALYZER"] {
        prefs.set(
          [URL(fileURLWithPath: analyzer).deletingLastPathComponent().path],
          forKey: "toolDirectories")
      }
      _ = try fixture(
        "Cargo.toml", "[package]\nname=\"example\"\nversion=\"0.1.0\"\nedition=\"2021\"\n")
      path = "src/main.rs"
      body =
        "fn double_it(value: i32) -> i32 { value * 2 }\nfn main() { let answer = double_it(21); }\n"
    default:
      _ = try fixture(
        "Package.swift",
        "// swift-tools-version: 6.0\nimport PackageDescription\nlet package = Package(name:\"Example\",targets:[.executableTarget(name:\"Example\")])\n"
      )
      path = "Sources/Example/main.swift"
      body = "func doubleIt(_ value: Int) -> Int { value * 2 }\nlet answer = doubleIt(21)\n"
    }
    let name = ext == "rs" ? "double_it" : "doubleIt"
    let file = try fixture(path, body)
    model.open(file)
    await model.toolTask?.value
    let service = model.languageService
    #expect(!service.needsShutdown)
    model.trustProject()
    for _ in 0..<160
    where !service.ready && service.state != .stopped && service.state != .unavailable {
      try await Task.sleep(for: .milliseconds(75))
    }
    guard service.ready else {
      Issue.record("Startup \(ext) · \(service.status)")
      await service.shutdown()
      return
    }
    let offset = (body as NSString).range(of: name, options: .backwards).location + 2
    do {
      // Indexing may finish after initialize, especially for Cargo and SwiftPM.
      let initialRevision = service.revision
      var found = false
      var lastError: Error?
      for _ in 0..<20 {
        do {
          let hover = try await service.hover(at: offset)
          let targets = try await service.definition(at: offset)
          if hover?.contents.isEmpty == false,
            targets.contains(where: {
              $0.selectionRange.start.line == 0
                && $0.url.resolvingSymlinksInPath() == file.resolvingSymlinksInPath()
            })
          {
            found = true
            break
          }
        } catch {
          // A server can cancel a read while indexing. Never retry a cancelled
          // task, a disconnected session or a different document revision.
          try Task.checkCancellation()
          guard service.ready, service.revision == initialRevision else { throw error }
          lastError = error
        }
        try await Task.sleep(for: .milliseconds(400))
      }
      try #require(
        found,
        "Hover or definition unavailable · \(lastError?.localizedDescription ?? service.status)")
      func symbolNames() async throws -> [String] {
        let revision = service.revision
        for _ in 0..<20 {
          do {
            let names = try await service.documentSymbols().map(\.name)
            if !names.isEmpty { return names }
          } catch is CancellationError {
            try Task.checkCancellation()
            guard service.ready, service.revision == revision else { throw CancellationError() }
          }
          try await Task.sleep(for: .milliseconds(100))
        }
        return []
      }
      let original = try await symbolNames()
      #expect(original.contains { $0.contains(name) })
      let changed = body.replacingOccurrences(of: name, with: "tripleIt")
      model.editor.insertText(
        changed, replacementRange: NSRange(location: 0, length: body.utf16.count))
      model.pauseForReview()
      let symbols = try await symbolNames()
      #expect(symbols.contains { $0.contains("tripleIt") })
      #expect(!symbols.contains { $0.contains(name) })
    } catch {
      await service.shutdown()
      throw error
    }
    await service.shutdown()
  }
}
