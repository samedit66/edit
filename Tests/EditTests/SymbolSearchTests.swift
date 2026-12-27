import AppKit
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
