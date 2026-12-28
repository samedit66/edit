import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

private func completionItem(_ json: String) throws -> CompletionItem {
  try JSONDecoder().decode(CompletionItem.self, from: Data(json.utf8))
}

extension ProjectTests {
  @MainActor private func completionWorkspace() -> Workspace {
    _ = NSApplication.shared
    return Workspace(root: root, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
  }

  @Test @MainActor func completionUndo() throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = completionWorkspace()
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled],
      backing: .buffered, defer: false)
    let scroll = NSScrollView()
    window.contentView = scroll
    let editor = model.editor
    scroll.documentView = editor
    let original = "# 🌊 Привет\r\nx = defaultdi"
    try Data(original.utf8).write(to: file)
    model.open(file)
    let item = try completionItem(
      #"{"label":"defaultdict (import collections)","insertText":"defaultdict","additionalTextEdits":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"from collections import defaultdict\n"}]}"#
    )
    let prefix = (original as NSString).range(of: "defaultdi")
    let plan = try #require(CompletionEdits(item, in: original, prefix: prefix))
    #expect(editor.applyCompletion(plan))
    let final = "from collections import defaultdict\r\n" + original + "ct"
    #expect(editor.string == final)
    #expect(editor.selectedRange().location == final.utf16.count)
    #expect(model.dirty)
    window.undoManager?.undo()
    #expect(editor.string == original)
    window.undoManager?.redo()
    #expect(editor.string == final)
    model.save()
    #expect(try String(contentsOf: file, encoding: .utf8) == final)
  }

  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_TEST_COMPLETION"] == "1"),
    arguments: ["ty", "basedpyright-langserver", "pylsp", "expert"])
  @MainActor func realCompletion(_ server: String) async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let elixir = server == "expert"
    let command = elixir ? ProcessInfo.processInfo.environment["EDIT_EXPERT"] ?? server : server
    let exe = try #require(LanguageServerRegistry.executable(command))
    let args = server == "ty" ? ["server"] : server == "pylsp" ? [] : ["--stdio"]
    let lang = elixir ? "elixir" : "python"
    let model = completionWorkspace()
    let service = model.languageService
    let editor = model.editor
    let controller = editor.completions
    service.registry.store(
      LanguageServerProvider(
        id: "test", name: server, languageID: lang, executable: exe.path, arguments: args))
    model.trustProject()
    service.registry.select("test", language: lang)
    let entry = root.appendingPathComponent(elixir ? "lib/demo.ex" : "main.py")
    if elixir {
      try FileManager.default.createDirectory(
        at: entry.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(
        """
        defmodule Demo.MixProject do
          use Mix.Project
          def project, do: [app: :demo, version: "0.1.0"]
        end
        """.utf8
      ).write(to: root.appendingPathComponent("mix.exs"))
    }
    let text = elixir ? "defmodule Demo do\n  def go, do: Enum.ma" : "import pathlib\npathlib.Pat"
    let suffix = elixir ? "\nend\n" : ""
    try Data((text + suffix).utf8).write(to: entry)
    model.open(entry)
    for _ in 0..<500 where !service.ready { try await Task.sleep(for: .milliseconds(20)) }
    try #require(service.completion != nil, "\(service.status)")
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 500), styleMask: [.titled],
      backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 800, height: 450))
    let search = NSSearchField(frame: NSRect(x: 0, y: 450, width: 250, height: 30))
    window.contentView?.addSubview(scroll)
    window.contentView?.addSubview(search)
    if elixir {
      scroll.documentView = editor
      #expect(window.makeFirstResponder(editor))
    }
    defer { withExtendedLifetime(window) {} }
    let offset = text.utf16.count
    editor.setSelectedRange(NSRange(location: offset, length: 0))
    let needle = elixir ? "map(" : "Path"
    // Expert starts its project engine asynchronously after initialize.
    for _ in 0..<(elixir ? 90 : 5) {
      controller.complete()
      for _ in 0..<100 where controller.active && controller.rows.isEmpty {
        try await Task.sleep(for: .milliseconds(30))
      }
      if controller.rows.contains(where: { $0.label.hasPrefix(needle) }) { break }
      try await Task.sleep(for: .milliseconds(500))
    }
    let i = try #require(controller.rows.firstIndex(where: { $0.label.hasPrefix(needle) }))
    let item = try await service.resolve(controller.rows[i])
    print(
      "REAL", server, item.label, item.insertTextFormat ?? 1,
      item.textEdit?.newText ?? item.insertText ?? "", service.signature?.triggerCharacters ?? [])
    #expect(item.documentation != nil)
    controller.accept(i)
    for _ in 0..<150 where editor.string == text + suffix {
      try await Task.sleep(for: .milliseconds(20))
    }
    if elixir {
      #expect(editor.string.contains("Enum.map(enumerable, fun)"))
      #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "enumerable")
      editor.insertText("[1, 2]", replacementRange: editor.selectedRange())
      try #require(controller.advance(backwards: false))
      #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "fun")
      try await Task.sleep(for: .milliseconds(1300))
      #expect(!model.dirty)
      #expect(try String(contentsOf: entry, encoding: .utf8) == editor.string)
      #expect(window.makeFirstResponder(search))
      #expect(search.currentEditor() != nil)
      #expect(window.makeFirstResponder(editor))
      #expect(controller.snippet != nil)
      #expect(controller.advance(backwards: true))
      #expect((editor.string as NSString).substring(with: editor.selectedRange()) == "[1, 2]")
      #expect(controller.advance(backwards: false))
      #expect(controller.advance(backwards: false))
      #expect(controller.snippet == nil)
    } else {
      #expect(editor.string.hasPrefix(text + "h"))
      if server != "pylsp" {
        editor.insertText(
          "\nx = defaultdi",
          replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        controller.complete()
        for _ in 0..<200 where controller.rows.isEmpty {
          try await Task.sleep(for: .milliseconds(20))
        }
        let index = try #require(
          controller.rows.firstIndex(where: { $0.label.hasPrefix("defaultdict") }))
        controller.accept(index)
        for _ in 0..<150 where !editor.string.contains("from collections import defaultdict") {
          try await Task.sleep(for: .milliseconds(20))
        }
        print("REAL", server, editor.string.debugDescription)
        #expect(editor.string.contains("from collections import defaultdict"))
        #expect(editor.string.contains("x = defaultdict"))
      }
    }
    let call =
      elixir
      ? "defmodule Demo do\n  def go, do: Enum.map([1], "
      : "def test(first, second): pass\ntest(1, "
    editor.insertText(
      call + (elixir ? suffix : "\n"),
      replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    editor.setSelectedRange(NSRange(location: call.utf16.count, length: 0))
    if service.signature != nil {
      controller.signature()
      for _ in 0..<150 where controller.signatureHelp == nil {
        try await Task.sleep(for: .milliseconds(20))
      }
      let help = try #require(controller.signatureHelp)
      print("REAL", server, help.signatures.first?.label ?? "", help.activeParameter ?? -1)
      #expect((help.signatures.first?.activeParameter ?? help.activeParameter) == 1)
    }
    model.closeFile()
    await service.shutdown()
  }
}

@Test func completionShapesAndRanking() throws {
  for preserve in [false, true] {
    for json in ["null", "[]", #"{"items":[],"isIncomplete":true}"#] {
      let list = try CompletionList.decode(Data(json.utf8), preserveItems: preserve)
      #expect(list.items.isEmpty)
      #expect(list.isIncomplete == json.hasPrefix("{"))
    }
  }
  let raw =
    #"[{"label":"append","sortText":"z"},{"label":"Apple"},{"label":"a_person"},{"label":"ap"},{"label":"Other","filterText":"apply","sortText":"a"},{"label":"other"}]"#
  let items = try CompletionList.decode(Data(raw.utf8), preserveItems: false).items
  #expect(
    CompletionItem.matching(items, prefix: "ap").map(\.label) == [
      "ap", "Other", "append", "Apple", "a_person",
    ])
}

@Test func completionRanges() throws {
  let source = "🌊 Привет\nprint"
  let prefix = NSRange(location: 10, length: 2)
  let item = try completionItem(
    #"{"label":"property","textEdit":{"insert":{"start":{"line":1,"character":0},"end":{"line":1,"character":2}},"replace":{"start":{"line":1,"character":0},"end":{"line":1,"character":5}},"newText":"property"}}"#
  )
  let plan = try #require(CompletionEdits(item, in: source, prefix: prefix))
  #expect(plan.changes.first?.range == (source as NSString).range(of: "print"))
  for position in ["0,1", "1,1", "2,0", "0,100"] {
    let pair = position.split(separator: ",")
    let point = #"{"line":\#(pair[0]),"character":\#(pair[1])}"#
    let bad = try completionItem(
      #"{"label":"item","additionalTextEdits":[{"range":{"start":\#(point),"end":\#(point)},"newText":"extra"}]}"#
    )
    #expect(CompletionEdits(bad, in: source, prefix: prefix) == nil)
  }
}

@Test func snippetPositions() throws {
  let snippet = try #require(Snippet(#"f(${2:fun}, ${1|🌊,item|}, \$) $0"#, enabled: true))
  #expect(snippet.text == "f(fun, 🌊, $) ")
  #expect(snippet.stops.map { (snippet.text as NSString).substring(with: $0) } == ["🌊", "fun", ""])
  #expect(snippet.stops.last?.location == snippet.text.utf16.count)
  #expect(Snippet("$1 + $2", enabled: false)?.text == "$1 + $2")
  #expect(Snippet("${1:missing", enabled: true) == nil)
  #expect(Snippet("${1/abc/def/}", enabled: true) == nil)
}

@Test func signatureLabels() throws {
  let raw =
    #"{"signatures":[{"label":"f(f, 🌊)","parameters":[{"label":"f"},{"label":[5,7]},{"label":[13,40]}]}]}"#
  let sig = try JSONDecoder().decode(SignatureHelp.self, from: Data(raw.utf8)).signatures[0]
  #expect(sig.parameterRange(0) == NSRange(location: 2, length: 1))
  #expect(sig.parameterRange(1) == NSRange(location: 5, length: 2))
  #expect(sig.parameterRange(2) == nil)
  #expect(sig.parameterRange(-1) == nil)
}

extension ProjectTests {
  @Test @MainActor func completionLifecycle() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = completionWorkspace()
    let service = model.languageService
    let editor = model.editor
    let controller = editor.completions
    let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py").path
    service.registry.store(
      LanguageServerProvider(
        id: "test", name: "complete", languageID: "python", executable: "/usr/bin/python3",
        arguments: [path, "lifecycle"]))
    model.trustProject()
    service.registry.select("test", language: "python")
    let py = root.appendingPathComponent("main.py")
    try Data("obj.old".utf8).write(to: py)
    model.open(py)
    for _ in 0..<200 where !service.ready { try await Task.sleep(for: .milliseconds(15)) }
    editor.setSelectedRange(NSRange(location: 3, length: 4))
    func type(_ ch: String) { editor.insertText(ch, replacementRange: editor.selectedRange()) }
    func waitForList() async throws {
      for _ in 0..<160 where controller.rows.isEmpty {
        try await Task.sleep(for: .milliseconds(10))
      }
      try #require(controller.rows.first?.label == "alpha")
    }
    let events = root.appendingPathComponent("events")
    // A provisional row is visible before the server has even received the new prefix.
    func receivedResolve(after marker: String) async throws -> Bool {
      for _ in 0..<200 {
        let log = try String(contentsOf: events, encoding: .utf8)
        if let match = log.range(of: marker),
          log[match.upperBound...].contains("completionItem/resolve")
        {
          return true
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      return false
    }
    type(".")
    try await waitForList()
    type("a")
    try await waitForList()
    controller.accept(0)
    try #require(try await receivedResolve(after: #""triggerKind": 3"#))
    type("l")
    try await waitForList()
    #expect(editor.string == "obj.al")
    controller.accept(0)
    for _ in 0..<150 where !editor.string.hasPrefix("import") {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(editor.string == "import example\nobj.alpha")
    #expect(editor.selectedRange().location == editor.string.utf16.count)
    type("(")
    for _ in 0..<150 where controller.signatureHelp == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(controller.signatureHelp?.activeParameter == 1)
    type(".")
    try await waitForList()
    controller.accept(0)
    try #require(try await receivedResolve(after: "obj.alpha(."))
    service.select(nil)
    #expect(!controller.active)
    await service.shutdown()
    #expect(editor.string == "import example\nobj.alpha(.")
    let log = try String(contentsOf: events, encoding: .utf8)
    #expect(log.contains(#""triggerKind": 3"#))
    #expect(log.contains("$/cancelRequest"))
    #expect(
      try #require(log.range(of: "textDocument/didChange")).lowerBound
        < #require(log.range(of: "textDocument/completion")).lowerBound)
    model.closeFile()
  }
}

@Test func firstLineImportAndSnippet() throws {
  let item = try completionItem(
    #"{"label":"call","insertTextFormat":2,"insertText":"call(${1:value})$0","additionalTextEdits":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"from module import call\n"}]}"#
  )
  let plan = try #require(CompletionEdits(item, in: "ca", prefix: NSRange(location: 0, length: 2)))
  #expect(plan.changes.count == 1)
  let final = try #require(plan.changes.first?.text)
  #expect(final == "from module import call\ncall(value)")
  #expect(plan.selection == (final as NSString).range(of: "value"))
  #expect(plan.stops.last?.location == final.utf16.count)
}

@Test func multipleCompletionEdits() throws {
  let item = try completionItem(
    #"{"label":"a","additionalTextEdits":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"newText":"abc"},{"range":{"start":{"line":1,"character":0},"end":{"line":1,"character":0}},"newText":"import x\n"}]}"#
  )
  let plan = try #require(
    CompletionEdits(item, in: "#\n\nx=al", prefix: NSRange(location: 5, length: 2)))
  #expect(plan.changes.count == 3)
  #expect(plan.selection == NSRange(location: 17, length: 0))
}

@Test func semanticMatchesAndCompletionTail() throws {
  let matches = try #require(NameMatch("StyleBuilder", "StB"))
  #expect(
    matches.ranges.map { ("StyleBuilder" as NSString).substring(with: $0) } == ["S", "t", "B"])
  #expect(SymbolIcon(symbol: 12) == SymbolIcon(completion: 3))
  #expect(SymbolIcon(symbol: 5) == SymbolIcon(completion: 7))
  let plan = try #require(
    CompletionEdits(
      completionItem(#"{"label":"append"}"#), in: "x.apold()",
      prefix: NSRange(location: 2, length: 2)))
  #expect(plan.changes.first?.range == NSRange(location: 2, length: 5))
}

extension ProjectTests {
  @MainActor @Test func acceptDuringResolve() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("complete")
    let editor = model.editor
    editor.setSelectedRange(NSRange(location: 5, length: 0))
    let controller = editor.completions
    let events = root.appendingPathComponent("events")
    func count() throws -> Int {
      try String(contentsOf: events, encoding: .utf8).components(
        separatedBy: "completionItem/resolve"
      ).count - 1
    }
    controller.complete()
    for _ in 0..<150 {
      if try count() > 0 { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(try count() == 1)
    controller.accept(0)
    for _ in 0..<150 where !editor.string.hasPrefix("import") {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(editor.string == "import example\nalpha = 2")
    #expect(try count() == 1)
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func previewWhileFlushingChanges() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("complete")
    let service = model.languageService
    service.update()
    // The next edit arrives while the first didChange is queued on the main actor.
    let edit = Task { @MainActor in
      model.editor.insertText(" ", replacementRange: NSRange(location: 5, length: 0))
      service.save()
    }
    let preview = try? await service.complete(at: 5, trigger: nil, incomplete: false)
    await edit.value
    #expect(preview?.items.first?.label == "alpha")
    await service.shutdown()
  }

  @MainActor @Test func continuousCompletionAndSignature() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("typing")
    let editor = model.editor
    let controller = editor.completions
    editor.setSelectedRange(NSRange(location: 5, length: 0))
    func type(_ ch: String) { editor.insertText(ch, replacementRange: editor.selectedRange()) }
    type("(")
    for _ in 0..<150 where controller.signatureHelp == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(controller.signatureHelp != nil)
    let down = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: 0, windowNumber: 0, context: nil, characters: "",
        charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: 125))
    #expect(controller.handle(down))
    #expect(controller.overload == 1)
    type("a")
    type("l")
    // The peer holds the first response until it sees the next change.
    let events = root.appendingPathComponent("events")
    func requested() throws -> Bool {
      try String(contentsOf: events, encoding: .utf8).contains("textDocument/completion")
    }
    for _ in 0..<150 {
      if try requested() { break }
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(try requested())
    #expect(controller.rows.isEmpty)
    for ch in "phabe" {
      type(String(ch))
      #expect(controller.signatureHelp != nil)
    }
    #expect(controller.overload == 1)
    for _ in 0..<150 where controller.rows.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(controller.rows.first?.label == "alphabetical")
    type("t")
    #expect(controller.rows.map(\.label) == ["alphabetical"])
    #expect(controller.signatureHelp != nil)
    controller.accept(0)
    #expect(editor.string == "alpha(alphabet = 2")
    for _ in 0..<150 where editor.string != "alpha(alphabetical = 2" {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(editor.string == "alpha(alphabetical = 2")
    #expect(controller.signatureHelp != nil)
    #expect(controller.rows.isEmpty)
    type(",")
    #expect(controller.signatureHelp != nil)
    type(")")
    #expect(!controller.active)
    await model.languageService.shutdown()
  }
}

@Test func pairedCompletionGeometry() throws {
  for width in [340, 860] {
    let viewport = NSRect(x: 100, y: 120, width: CGFloat(width), height: 240)
    let text = NSAttributedString(string: String(repeating: "parameter\n", count: 100))
    for y in [125, 226, 334] {
      let caret = NSRect(x: viewport.maxX - 5, y: CGFloat(y), width: 0, height: 20)
      let signature = try #require(
        CompletionLayout(
          viewport: viewport, caret: caret,
          listWidth: 0, listHeight: 0, text: text, paired: true))
      let completion = try #require(
        CompletionLayout(
          viewport: viewport, caret: caret,
          listWidth: 338, listHeight: 230, text: text, paired: true))
      #expect(viewport.contains(signature.frame))
      #expect(viewport.contains(completion.frame))
      #expect(!signature.frame.intersects(completion.frame))
      #expect(!completion.list.intersects(completion.help))
      if y == 226 {
        #expect(signature.frame.minY > caret.maxY)
        #expect(completion.frame.maxY < caret.minY)
      }
    }
  }
}
