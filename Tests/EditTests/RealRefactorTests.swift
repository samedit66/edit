import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

// Opt-in tests against disposable source checkouts. Expert can warm its
// project engine well after the LSP initialize response.
extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_REFACTOR_PROJECTS"] != nil),
    arguments: ["ty", "basedpyright-langserver", "pylsp", "expert", "ruff"])
  @MainActor func realRefactoring(_ name: String) async throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let env = ProcessInfo.processInfo.environment
    let ex = name == "expert"
    let path = try #require(env["EDIT_REFACTOR_PROJECTS"])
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
      LanguageServerRegistry.executable(ex ? env["EDIT_EXPERT"] ?? name : name))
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
    let caps = service.capabilities
    print(
      "REAL6", name, "rename", caps.rename, "prepare", caps.prepareRename, "actions",
      caps.codeAction, "resolve", caps.codeActionResolve)
    var initial = model.editor.string
    let change = ex ? "Encode.encode(input" : "StyleBuilder()"
    func verify(_ batch: WorkspaceEdits, _ operation: String) async throws {
      try await model.applyEdits(batch)
      if batch.local { model.save() }
      if let python = env["EDIT_REFACTOR_PYTHON"] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ex ? "/usr/bin/env" : python)
        process.arguments = ex ? ["mix", "test"] : ["-m", "pytest", "-q"]
        var environment = env
        environment["MIX_ENV"] = "test"
        environment["PYTHONPATH"] = project.appendingPathComponent("src").path
        environment["PYTHONPYCACHEPREFIX"] = root.appendingPathComponent("cache-" + operation).path
        process.environment = environment
        process.currentDirectoryURL = project
        try process.run()
        await Task.detached { process.waitUntilExit() }.value
        print("REAL6", name, operation, "suite status", process.terminationStatus)
        #expect(process.terminationStatus == 0, "Suite failed for \(operation) on \(name)")
      }
      for item in batch.files {
        #expect(try Data(contentsOf: item.url) == item.after.original)
      }
      if batch.local {
        let item = try #require(batch.files.first)
        try item.before.original.write(to: item.url, options: .atomic)
        model.checkDisk()
      } else {
        try await model.replayProjectEdit()
      }
      for item in batch.files {
        #expect(try Data(contentsOf: item.url) == item.before.original)
      }
      #expect(model.editor.string == initial)
    }
    if ex {
      for _ in 0..<45 {
        if let values = try? await service.workspaceSymbols("Jason"), !values.isEmpty { break }
        try await Task.sleep(for: .milliseconds(500))
      }
    }
    if ex && caps.codeAction {
      let expression = (initial as NSString).range(
        of: "Enum.into(opts, %{escape: :json, maps: :naive})")
      try #require(expression.location != NSNotFound)
      var actions = [CodeAction]()
      for _ in 0..<12 {
        actions = try await service.codeActions(expression)
        if actions.contains(where: { $0.title == "Extract variable" }) { break }
        try await Task.sleep(for: .milliseconds(500))
      }
      print("REAL6 Expert actual actions", actions.map { $0.title + " " + ($0.disabled ?? "") })
      let extract = try #require(actions.first { $0.title == "Extract variable" })
      let edit = try await service.actionEdit(extract)
      let batch = try await model.prepareEdits(edit)
      #expect(batch.local)
      #expect(batch.files.first?.after.text.contains("extracted_variable") == true)
      try await verify(batch, "extract")
    }
    if ex && !caps.rename {
      // Use Expert's actual locations as a cross-check. The following edits are
      // test fixtures only. References are not a substitute for server rename.
      let call = (initial as NSString).range(of: change)
      try #require(call.location != NSNotFound)
      model.search.references(at: call.location + 9)
      for _ in 0..<600 where model.search.searching { try await Task.sleep(for: .milliseconds(20)) }
      let references = try #require(model.search.lastReferences)
      print("REAL6", name, "alias references", references.rows.map { $0.label })
      #expect(references.files >= 2)
      model.search.clear()
      let encode = project.appendingPathComponent("lib/encode.ex")
      func fixture(_ url: URL, _ pattern: String, _ old: String, _ new: String) throws -> [[String:
        Any]]
      {
        let source = try String(contentsOf: url, encoding: .utf8)
        let lines = LineIndex(source)
        let regex = try NSRegularExpression(pattern: pattern)
        return try regex.matches(
          in: source, range: NSRange(location: 0, length: source.utf16.count)
        ).map {
          let span = $0.range(at: 1)
          #expect((source as NSString).substring(with: span) == old)
          return [
            "range": [
              "start": try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(lines.position(span.location))),
              "end": try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(lines.position(NSMaxRange(span)))),
            ], "newText": new,
          ]
        }
      }
      let replacements = try fixture(file, #"Encode\.(encode)\("#, "encode", "encode_payload")
      let definition = try fixture(encode, #"(?:def|@spec) (encode)\("#, "encode", "encode_payload")
      let rename = try fixture(file, #"\b(do_encode)\("#, "do_encode", "perform_encode")
      let local = try fixture(
        encode, #"(?:def encode\(|\{:ok, value\()(value),"#, "value", "payload")
      try #require(
        replacements.count == 3 && definition.count == 2 && local.count == 2 && rename.count >= 4)
      let changes: [String: Any] = [
        file.absoluteString: replacements + rename, encode.absoluteString: definition + local,
      ]
      let payload = try JSONSerialization.data(withJSONObject: ["changes": changes])
      let fixtureEdit = try JSONDecoder().decode(WorkspaceEdit.self, from: payload)
      let batch = try await model.prepareEdits(fixtureEdit)
      print("REAL6", name, "fixture changes", batch.files.map { $0.plan.changes.count })
      try await verify(batch, "fixture")
    }
    if caps.rename {
      for (needle, shift, newName)
        in (ex
        ? [
          ("do_encode(input, %{pretty: true}", 11, "payload"),
          ("do_encode(input, %{pretty: true}", 1, "perform_encode"), (change, 9, "encode_payload"),
        ]
        : [
          ("_sb =", 1, "_builder"), ("style.as_bg()", 7, "as_background"),

          (change, 2, "ColorBuilder"),
        ])
      {
        if !ex {
          let current =
            needle == "style.as_bg()"
            ? file.deletingLastPathComponent().appendingPathComponent("stylize.py") : file
          if current != model.document?.url {
            model.open(current)
            initial = model.editor.string
          }
        }
        let span = (initial as NSString).range(of: needle)
        try #require(span.location != NSNotFound)
        let point = span.location + shift
        let placeholder = try await service.prepareRename(at: point)
        let edit = try await service.rename(at: point, to: newName)
        let batch = try await model.prepareEdits(edit)
        print(
          "REAL6", name, newName, placeholder ?? "-", batch.files.count,
          batch.files.reduce(0) { $0 + $1.plan.changes.count },
          batch.files.map { $0.url.lastPathComponent })
        #expect(batch.files.contains { $0.after.text.contains(newName) })
        if newName == "ColorBuilder" { #expect(batch.files.count >= 2) }
        try await verify(batch, newName)
      }
    }
    if caps.codeAction {
      let snippet =
        ex
        ? "defmodule Example do\n  def check(unused), do: 1 + 2\nend\n"
        : "import sys\nimport os\nitems = defaultdict(list)\n"
      let sample = file.deletingLastPathComponent().appendingPathComponent(
        ex ? "example.ex" : "example.py")
      try Data(snippet.utf8).write(to: sample)
      model.open(sample)
      for _ in 0..<120 where model.editor.diagnostics.isEmpty {
        try await Task.sleep(for: .milliseconds(20))
      }
      let range = (snippet as NSString).range(of: ex ? "unused" : "defaultdict")
      for only in ["quickfix", "source.organizeImports"] {
        let actions = try await service.codeActions(
          only == "quickfix" ? range : NSRange(location: 0, length: snippet.utf16.count), only: only
        )
        .filter { $0.kind == only || $0.kind?.hasPrefix(only + ".") == true }
        print("REAL6", name, only, actions.map { $0.title + " " + ($0.disabled ?? "") })
        if name == "ruff" && only == "source.organizeImports" { #expect(!actions.isEmpty) }
        if ["ty", "basedpyright-langserver"].contains(name) && only == "quickfix" {
          #expect(actions.contains { $0.title.contains("defaultdict") })
        }
        var chosen: WorkspaceEdits?
        for action in actions where action.disabled == nil {
          let edit = try await service.actionEdit(action)
          let batch = try await model.prepareEdits(edit)
          if chosen == nil { chosen = batch }
          print(
            "REAL6", name, "action", action.title,
            batch.files.first?.after.text.debugDescription ?? "")
        }
        if let chosen {
          try await model.applyEdits(chosen)
          #expect(model.editor.string != snippet)
          if name == "ruff" && only == "source.organizeImports" {
            #expect(model.editor.string.hasPrefix("import os\nimport sys"))
          }
          model.editor.insertText(
            snippet, replacementRange: NSRange(location: 0, length: model.editor.string.utf16.count)
          )
          model.save()
          try await Task.sleep(for: .milliseconds(550))
        }
      }
    }
    model.closeFile()
    await service.shutdown()
  }
}
