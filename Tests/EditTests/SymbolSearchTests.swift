import AppKit
import LanguageServer
import Testing

@testable import edit

extension ProjectTests {
  @MainActor @Test func documentSymbolSearch() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("symbols")
    let search = model.search
    model.move(Position(column: 3))
    model.showDocumentSymbols()
    for _ in 0..<100 where search.searching { try await Task.sleep(for: .milliseconds(10)) }
    #expect(search.mode == .documentSymbols && search.results.count == 1)
    search.update("@apa")
    for _ in 0..<100 where search.searching { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.navigation.back.isEmpty)
    search.openSelected()
    #expect(model.position.column == 1 && !search.visible)
    model.goBack()
    #expect(model.position.column == 3)
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.components(separatedBy: "textDocument/documentSymbol").count == 2)
    search.update("\\@test")
    #expect(search.term == "@test" && search.mode == .files)
    search.clear()
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func projectSymbolSearch() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("symbols")
    let search = model.search
    model.move(Position(column: 4))
    model.showWorkspaceSymbols()
    #expect(search.mode == .workspaceSymbols && !search.searching)
    search.update("#obsolete")
    search.update("#alpha")
    for _ in 0..<150 where search.searching { try await Task.sleep(for: .milliseconds(10)) }
    try #require(search.results.count == 1)
    search.openSelected()
    for _ in 0..<150 where search.searching { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.position.column == 1 && !search.visible)
    model.goBack()
    #expect(model.position.column == 4)
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("workspaceSymbol/resolve") && !log.contains("obsolete"))
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func referenceSession() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let other = root.appendingPathComponent("other.py")
    try Data("alpha+alpha".utf8).write(to: other)
    let model = try await openNavigationFixture("symbols")
    let search = model.search
    model.move(Position(column: 2))
    func wait() async throws {
      for _ in 0..<150 where search.searching || search.lastReferences?.rows.last?.preview == nil {
        try await Task.sleep(for: .milliseconds(10))
      }
    }
    model.findReferences()
    try await wait()
    #expect(search.results.count == 3)
    #expect(search.lastReferences?.rows.first?.preview == "alpha = 2")
    #expect(search.lastReferences?.files == 2)
    #expect(search.resultGroups == [0..<1, 1..<3])
    search.update("other")
    #expect(search.results.last?.hint.hasSuffix("\nalpha+alpha") == true)
    #expect(search.results.count == 2)
    #expect(search.referenceCount == "2 of 3 in 1 file")
    #expect(search.resultGroups == [0..<2])
    search.navigate(by: 1)
    search.refreshReferences()
    try await wait()
    #expect(search.selectedIndex == 1)
    search.navigate(by: -1)
    search.toggleDeclaration()
    try await wait()
    #expect(search.query == "other")
    #expect(search.results.count == 2)
    search.openSelected()
    #expect(model.document?.url == other && model.position.column == 1)
    model.nextReference()
    #expect(model.position.column == 7)
    model.previousReference()
    #expect(model.position.column == 1)
    model.showLastReferences()
    #expect(search.visible && search.results.count == 2 && search.query == "other")
    search.clear()
    model.goBack()
    #expect(model.position.column == 7)
    model.editor.insertText("x", replacementRange: model.editor.selectedRange())
    model.nextReference()
    #expect(search.lastReferences?.stale == true)
    #expect(model.navigationMessage?.contains("References changed") == true)
    model.languageService.select(nil)
    #expect(search.lastReferences == nil)
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func manyReferencesAndChangedFile() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("symbols")
    let other = root.appendingPathComponent("other.py")
    try Data("alpha+alpha".utf8).write(to: other)
    let session = ReferenceSession(
      name: "alpha", origin: other, position: LineIndex("").position(0), language: "python",
      serverID: "nav", includeDeclaration: true)
    let source = String(repeating: "alpha ", count: 3000)
    let lines = LineIndex(source)
    let targets = try (0..<3000).map { i in
      let raw =
        #"{"uri":"\#(other.absoluteString)","range":{"start":{"line":0,"character":\#(6*i)},"end":{"line":0,"character":\#(6*i+5)}}}"#
      return try JSONDecoder().decode(DefinitionTarget.self, from: Data(raw.utf8))
    }
    session.load(targets + targets, model: model) {}
    #expect(session.rows.count == 3000)
    session.cancel()
    var row = try #require(session.rows.first)
    row.render(source, lines: lines, word: "alpha")
    #expect(row.emphasis != nil)
    model.findReferences()
    for _ in 0..<150 where model.search.lastReferences?.rows.last?.preview == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    try Data("new line\nalpha+alpha".utf8).write(to: other)
    model.search.select(1)
    #expect(model.document?.url != other)
    #expect(model.search.lastReferences?.stale == true)
    #expect(model.navigation.back.isEmpty)
    #expect(model.navigationMessage?.contains("References changed") == true)
    await model.languageService.shutdown()
  }
}
