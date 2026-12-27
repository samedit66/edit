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
