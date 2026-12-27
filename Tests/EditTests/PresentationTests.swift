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
    #expect(service.problems.count(root).errors == 1 && service.problems.totals.total == 2)
    #expect(model.filteredProblems.count == 2)
    model.problemFilter = "other.py"
    #expect(model.filteredProblems.count == 1)
    model.onlyCurrentProblems = true
    #expect(model.filteredProblems.isEmpty)
    model.problemFilter = "42"
    #expect(model.filteredProblems.count == 1)
    model.nextProblem()
    #expect(model.selectedProblem?.url == model.document?.url)
    service.select(nil)
    #expect(service.problems.totals.total == 0)
    #expect(service.problems.items(url, language: "python").isEmpty)
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func documentPull() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("pull")
    let service = model.languageService
    for _ in 0..<250 where model.editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(
      service.problems.items(root.appendingPathComponent("related.py"), language: "python").count
        == 1)
    let url = try #require(model.document?.url)
    service.refreshDiagnostics()
    for _ in 0..<250 where service.problems.entries["python"]?[url]?.resultID != "B" {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(service.problems.entries["python"]?[url]?.resultID == "B")
    #expect(model.editor.diagnostics.count == 1)
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func workspacePull() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("pull")
    let service = model.languageService
    let url = root.appendingPathComponent("closed.py")
    for _ in 0..<300 where service.problems.items(url, language: "python").isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(service.problems.items(url, language: "python").count == 1)
    #expect(model.editor.diagnostics.count == 1)
    await service.shutdown()
  }
}
