import AppKit
import Testing

@testable import edit

private enum SingleFile: String, CaseIterable {
  case py, exs, js, jsx, ts, tsx, swift, rs, e
}

extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_SINGLE_FILE"] == "1"),
    arguments: SingleFile.allCases)
  @MainActor private func singleFileLSP(_ ext: SingleFile) async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let (language, source, symbol): (String, String, String) =
      switch ext {
      case .py: ("python", "import pathlib\npathlib.Path()\npathlib.Pa", "Path")
      case .exs: ("elixir", "Enum.map([], &inspect/1)", "map")
      case .js, .jsx: ("javascript", "const value = 'abc';\nvalue.toUpperCase()", "toUpperCase")
      case .ts, .tsx:
        ("typescript", "const value: string = 'abc';\nvalue.toUpperCase()", "toUpperCase")
      case .swift: ("swift", "let value = \"abc\"\nvalue.uppercased()", "uppercased")
      case .rs:
        (
          "rust", "struct Demo { answer: i32 }\nfn read(x: Demo) -> i32 { x.answer + x.an }",
          "answer"
        )
      case .e:
        (
          "eiffel",
          "class DEMO\nfeature\n  answer: INTEGER = 42\n  read: INTEGER do Result := Current.answer end\nend",
          "answer"
        )
      }
    let url = try fixture("single/demo." + ext.rawValue, source)
    let target = try Target(url.path)
    let folder = url.deletingLastPathComponent()
    try #require(target.root == folder)
    _ = NSApplication.shared
    let model = Workspace(
      root: target.root, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    let service = model.languageService
    try model.start(target)
    await model.toolTask?.value
    try #require(model.tools?.root == folder)
    try #require(service.language == language)
    #expect(model.editor.string == source)
    #expect(service.state == .restricted)
    model.trustProject()
    do {
      try await checkSuggestions(service, source: source, symbol: symbol)
      if language == "rust" {
        let names = try await service.documentSymbols().map(\.name)
        #expect(names.contains("Demo"))
        #expect(names.contains("answer"))
        #expect(names.contains("read"))
      }
    } catch {
      await service.shutdown()
      throw error
    }
    await service.shutdown()
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_SINGLE_FILE"] == "1"))
  @MainActor func switchStandaloneRustFiles() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let first = try fixture(
      "single/first.rs",
      "struct First { length: i32 }\nfn read(x: First) -> i32 { x.length + x.le }")
    let second = try fixture(
      "single/second.rs",
      "struct Second { width: i32 }\nfn read(x: Second) -> i32 { x.width + x.wi }")
    _ = NSApplication.shared
    let model = Workspace(
      root: first.deletingLastPathComponent(),
      preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    model.trustProject()
    do {
      var firstPID: Int32?
      for (file, symbol) in [(first, "length"), (second, "width"), (first, "length")] {
        model.open(file)
        await model.toolTask?.value
        try #require(model.document?.url == file)
        try await checkSuggestions(
          model.languageService, source: model.editor.string, symbol: symbol)
        let pid = try #require(await model.languageService.processIdentifier)
        if let firstPID {
          #expect(pid == firstPID)
        } else {
          firstPID = pid
        }
      }
    } catch {
      await model.languageService.shutdown()
      throw error
    }
    await model.languageService.shutdown()
  }

  @MainActor private func checkSuggestions(
    _ service: LanguageService, source: String, symbol: String
  ) async throws {
    for _ in 0..<500 where service.state == .starting {
      try await Task.sleep(for: .milliseconds(30))
    }
    try #require(service.ready, "\(service.guidance ?? service.status)")
    let text = source as NSString
    let hover = text.range(of: symbol, options: .backwards)
    let prefix = text.range(of: String(symbol.prefix(2)), options: .backwards)
    try #require(hover.location != NSNotFound && prefix.location != NSNotFound)
    var completed = false
    var hovered = false
    // Some servers (especially Expert) finish indexing after initialize.
    let deadline = ContinuousClock.now + .seconds(30)
    repeat {
      if !completed {
        let result = try await service.complete(
          at: NSMaxRange(prefix), trigger: nil, incomplete: false)
        completed = result.items.contains { $0.label.hasPrefix(symbol) }
      }
      if !hovered {
        let contents = try await service.hover(at: hover.location + 1)?.contents ?? []
        hovered = contents.contains { part in
          switch part {
          case .text(let value), .markdown(let value), .code(let value):
            return service.language == "rust" ? value.contains(symbol) : !value.isEmpty
          }
        }
      }
      if completed && hovered { break }
      try await Task.sleep(for: .milliseconds(500))
    } while ContinuousClock.now < deadline
    #expect(completed, "Missing completion for \(symbol)")
    #expect(hovered, "Missing hover for \(symbol)")
  }
}
