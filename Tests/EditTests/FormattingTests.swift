import AppKit
import LanguageServer
import Testing

@testable import edit

@Test func formatMapping() {
  let source = "head\n  return a+b\nmiddle\n🌊=1\nend\n"
  let new = "head\n    return a + b\nmiddle\n🌊 = 1\nend\n"
  let plan = TextEditPlan.replacement(from: source, to: new)
  #expect(plan.applying(to: source) == new)
  #expect(plan.changes.count == 2)
  let span = (source as NSString).range(of: "b\n")
  #expect(plan.mapSelection(span, in: source) == (new as NSString).range(of: "b\n"))
  for value in ["", "🌊", "a\n", "a\nb\n", "head\n", "h\r\n", "head\n🌊=1\nend\n"] {
    #expect(TextEditPlan.replacement(from: source, to: value).applying(to: source) == value)
  }
}

extension ProjectTests {
  @MainActor @Test(arguments: ["format", "formatNull"]) func formattingProtocol(_ mode: String)
    async throws
  {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture(mode)
    let service = model.languageService
    #expect(
      service.capabilities.formatting && service.capabilities.rangeFormatting
        && service.capabilities.onTypeFormatting)
    let options = FormattingOptions(tabSize: 2, insertSpaces: false)
    let all = try await service.format(nil, options: options)
    #expect((all == nil) == (mode == "formatNull"))
    let edits = try await service.format(NSRange(location: 1, length: 3), options: options)
    if mode == "format" {
      #expect(edits?.first?.range.start.character == 1)
      #expect(edits?.first?.range.end.character == 4)
    }
    await service.shutdown()
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("\"tabSize\": 2") && log.contains("\"insertSpaces\": false"))
    #expect(log.contains("shutdown null") && log.contains("exit null"))
  }
}

@Test func formatterChoiceAndArguments() throws {
  let suite = UUID().uuidString
  let preferences = try #require(UserDefaults(suiteName: suite))
  defer { preferences.removePersistentDomain(forName: suite) }
  let py = FormatterRegistry(preferences: preferences, language: "python")
  let ex = FormatterRegistry(preferences: preferences, language: "elixir")
  let server = FormattingProvider.server("test", true, false)
  #expect(py.resolve(server: server) == server)
  let custom = CLIFormatter(
    id: "custom", name: "Cat", language: "python", executable: "/bin/cat", arguments: [],
    selectionArguments: [])
  py.store(custom)
  #expect(py.resolve(server: server) == .cli(custom) && ex.custom.isEmpty)
  py.remove(custom)
  #expect(py.choice == "auto" && py.custom.isEmpty)
  py.choice = "black"
  #expect(py.resolve(server: server)?.name == "Black")
  py.choice = "none"
  #expect(py.resolve(server: server) == nil)
  #expect(ex.resolve(server: server) == server)
  #expect(py.options.tabSize == 4 && ex.options.tabSize == 2)
  let root = URL(fileURLWithPath: "/tmp/with space")
  let request = FormattingRequest(
    source: "🌊ab\nxyz", file: root.appendingPathComponent("{project}.py"), project: root,
    selection: NSRange(location: 2, length: 3), options: py.options)
  let args = try request.arguments(for: py.tools[0])
  #expect(args.contains("1:2-2:1"))
  #expect(args.contains(request.file.path))
  #expect(try request.arguments(for: py.tools[1]).contains("--line-ranges=1-1"))
  #expect(throws: (any Error).self) { try request.arguments(for: py.tools[2]) }
}
extension ProjectTests {
  @MainActor @Test func documentFormatting() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("format")
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 500, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = model.editor
    #expect(try await model.formatDocument())
    #expect(model.editor.string == "ALPHA = 2" && model.dirty)
    #expect(try await !model.formatDocument())
    window.undoManager?.undo()
    #expect(model.editor.string == "alpha = 2")
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func selectionFormatting() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("format")
    #expect(!model.canFormat(selection: true))
    model.editor.setSelectedRange(NSRange(location: 1, length: 3))
    #expect(try await model.formatDocument(selection: true))
    #expect(model.editor.string == "aALPHAa = 2")
    let request = FormattingRequest(
      source: "abc\n🌊=1\nend", file: root, project: root,
      selection: NSRange(location: 4, length: 2), options: model.formatters!.options)
    #expect(!request.requiresReview("abc\n🌊 = 1\nend"))
    #expect(request.requiresReview("ABC\n🌊 = 1\nend"))
    #expect(request.requiresReview("abc\n🌊 = 1end"))
    model.formatters?.choice = "blue"
    #expect(!model.canFormat(selection: true))
    await model.languageService.shutdown()
  }
}
@Test func cliFormatting() async throws {
  let root = FileManager.default.temporaryDirectory
  let request = FormattingRequest(
    source: "abc🌊\r\n", file: root.appendingPathComponent("a b.py"), project: root, selection: nil,
    options: .init(tabSize: 4, insertSpaces: true))
  func tool(_ path: String, _ args: [String] = []) -> CLIFormatter {
    CLIFormatter(
      id: "test", name: "test", language: "python", executable: path, arguments: args,
      selectionArguments: [])
  }
  #expect(try await request.run(tool("/bin/cat")) == request.source)
  #expect(try await request.run(tool("/usr/bin/tr", ["a", "A"])) == "Abc🌊\r\n")
  #expect(
    try await request.run(tool("/bin/echo", ["{file}", "$PATH"])) == request.file.path
      + " $PATH\r\n")
  for command in [
    tool("/missing"), tool("/usr/bin/false"), tool("/usr/bin/true"),
    tool("/usr/bin/printf", ["\\377"]), tool("/bin/sleep", ["2"]),
  ] {
    await #expect(throws: (any Error).self) {
      try await request.run(command, timeout: .milliseconds(100))
    }
  }
}
extension ProjectTests {
  @MainActor @Test(arguments: ["format", "formatNull"]) func explicitFormatSave(_ mode: String)
    async throws
  {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture(mode)
    let file = try #require(model.document?.url)
    let draft = "alpha = 3"
    model.editor.string = draft
    model.editor.didChangeText()
    model.saveExplicitly()
    #expect(try String(contentsOf: file, encoding: .utf8) == draft)
    model.formatters?.onSave = true
    model.editor.string = "alpha = 4"
    model.editor.didChangeText()
    for _ in 0..<300 where model.dirty { try await Task.sleep(for: .milliseconds(15)) }
    #expect(try String(contentsOf: file, encoding: .utf8) == "alpha = 4")
    model.editor.string = "alpha = 5"
    model.editor.didChangeText()
    model.saveExplicitly()
    for _ in 0..<100 where model.editor.refactor.busy {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(!model.dirty)
    #expect(
      try String(contentsOf: file, encoding: .utf8)
        == (mode == "format" ? "ALPHA = 5" : "alpha = 5"))
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func staleFormatting() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("formatSlow")
    model.editor.formatDocument()
    for _ in 0..<300 where model.formattingStatus == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(model.formattingStatus != nil)
    model.editor.string = "new draft"
    model.editor.didChangeText()
    try Data().write(to: root.appendingPathComponent("release-format"))
    for _ in 0..<300 where model.formattingID != nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(model.editor.string == "new draft" && model.formattingStatus == nil)
    model.languageService.select(nil)
    let registry = try #require(model.formatters)
    registry.store(
      CLIFormatter(
        id: "slow", name: "Sleep", language: "python", executable: "/bin/sleep", arguments: ["5"],
        selectionArguments: []))
    model.editor.formatDocument()
    for _ in 0..<300 where model.formattingID == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(model.formattingID != nil)
    registry.choice = "none"
    model.formatterChanged()
    for _ in 0..<300 where model.formattingID != nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(model.formattingID == nil && !model.editor.refactor.busy)
    #expect(model.editor.string == "new draft")
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func formattingShortcuts() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("format")
    for selection in [false, true] {
      model.editor.setSelectedRange(NSRange(location: 1, length: 3))
      let event = try #require(
        NSEvent.keyEvent(
          with: .keyDown, location: .zero,
          modifierFlags: selection ? [.control, .option] : [.option, .shift], timestamp: 0,
          windowNumber: 0, context: nil, characters: "÷", charactersIgnoringModifiers: "F",
          isARepeat: false, keyCode: 3))
      model.editor.keyDown(with: event)
      for _ in 0..<100 where model.editor.refactor.busy {
        try await Task.sleep(for: .milliseconds(15))
      }
      #expect(model.editor.string == (selection ? "AALPHAA = 2" : "ALPHA = 2"))
    }
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test(arguments: ["formatInvalid", "formatOutside", "format"]) func rejectedFormatting(
    _ mode: String
  ) async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture(mode)
    let file = try #require(model.document?.url)
    if mode == "format" { try Data("external".utf8).write(to: file) }
    if mode == "formatOutside" {
      // Start from a saved fixture so autosave cannot race the disk assertion.
      try #require(!model.dirty && model.editor.string == "alpha = 2\nbeta = 3")
      model.editor.setSelectedRange(NSRange(location: 10, length: 4))
    }
    let source = model.editor.string
    let disk = try Data(contentsOf: file)
    // An out-of-range edit needs approval and cannot apply without a review window.
    await #expect(throws: (any Error).self) {
      try await model.formatDocument(selection: mode == "formatOutside")
    }
    #expect(model.editor.string == source)
    #expect(try Data(contentsOf: file) == disk)
    await model.languageService.shutdown()
  }

  @MainActor @Test func cliWithoutServer() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("format")
    model.languageService.select(nil)
    let registry = try #require(model.formatters)
    registry.store(
      CLIFormatter(
        id: "caps", name: "Caps", language: "python", executable: "/usr/bin/tr",
        arguments: ["a-z", "A-Z"], selectionArguments: []))
    try #require(try await model.formatDocument())
    #expect(model.editor.string == "ALPHA = 2")
    registry.store(
      CLIFormatter(
        id: "failure", name: "Failure", language: "python", executable: "/usr/bin/false",
        arguments: [], selectionArguments: []))
    registry.onSave = true
    model.saveExplicitly()
    for _ in 0..<300 where model.editor.refactor.busy {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(model.navigationMessage?.contains("Formatting failed") == true)
    let file = try #require(model.document?.url)
    #expect(try String(contentsOf: file, encoding: .utf8) == "ALPHA = 2")
    await model.languageService.shutdown()
  }
}
