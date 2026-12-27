import AppKit
import LanguageServer
import Testing

@testable import edit

extension ProjectTests {
  @MainActor @Test func projectPush() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("project")
    let service = model.languageService
    for _ in 0..<200 where model.editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    let url = root.appendingPathComponent("other.py")
    let item = try #require(service.problems.items(url, language: "python").first)
    #expect(item.tags == [1] && item.severity == 4 && item.code == "42")
    #expect(model.editor.diagnostics.first?.severity == 1)
    service.select(nil)
    #expect(service.problems.items(url, language: "python").isEmpty)
    await service.shutdown()
  }
}
