import AppKit
import LanguageServer
import Testing

@testable import edit

extension ProjectTests {
  @MainActor @Test func continuousTypingPresentation() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    let service = model.languageService
    let layout = try #require(editor.layoutManager)
    for _ in 0..<250 where editor.semanticTokens.isEmpty || editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    let row = try #require(model.filteredProblems.first)
    model.selectedProblem = row.id
    func visible(_ offset: Int) -> Bool {
      editor.semanticTokens.first?.range.location == offset
        && editor.diagnostic(at: offset) != nil
        && layout.temporaryAttribute(
          .foregroundColor, atCharacterIndex: offset, effectiveRange: nil) != nil
        && layout.temporaryAttribute(.underlineStyle, atCharacterIndex: offset, effectiveRange: nil)
          != nil
    }
    try #require(visible(0))
    editor.setSelectedRange(NSRange(location: 9, length: 0))
    for ch in "34567890" {
      editor.insertText(String(ch), replacementRange: editor.selectedRange())
      try await Task.sleep(for: .milliseconds(45))
      #expect(visible(0))
      #expect(model.filteredProblems.first?.id == row.id)
      #expect(service.problems.count(row.url).errors == 1 && service.problems.totals.errors == 1)
    }
    editor.insertText("🌊\n", replacementRange: NSRange(location: 0, length: 0))
    #expect(visible(3))
    #expect(model.filteredProblems.first?.item.range.start.line == 1)
    #expect(model.filteredProblems.first?.id == row.id)
    editor.insertText("", replacementRange: NSRange(location: 0, length: 3))
    #expect(visible(0))
    try await Task.sleep(for: .milliseconds(500))
    #expect(visible(0))
    #expect(model.filteredProblems.first?.id == row.id)
    editor.insertText("z", replacementRange: NSRange(location: 0, length: 1))
    #expect(editor.semanticTokens.isEmpty && editor.diagnostics.isEmpty)
    #expect(model.filteredProblems.isEmpty && service.problems.totals.total == 0)
    #expect(model.selectedProblem == nil)
    await service.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func quickFixWaitsForUpdatedProblem() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("actions")
    let editor = model.editor
    let service = model.languageService
    editor.setFrameSize(NSSize(width: 720, height: 340))
    for _ in 0..<200 where editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    let row = try #require(model.filteredProblems.first)
    editor.insertText("3", replacementRange: NSRange(location: 9, length: 0))
    let pending = try #require(model.filteredProblems.first)
    #expect(pending.item.provisional)
    #expect(pending.id == row.id)
    model.fixProblem(pending)
    #expect(model.selectedProblem == nil)
    let span = try #require(editor.diagnostics.first?.range)
    await #expect(throws: RefactorError.self) {
      try await service.codeActions(span, only: "quickfix")
    }
    for _ in 0..<200 where editor.diagnostics.first?.problem.provisional != false {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.filteredProblems.first?.item.provisional == false)
    #expect(model.filteredProblems.first?.id == row.id)
    let actions = try await service.codeActions(span)
    #expect(actions.first?.preferred == true)
    await service.shutdown()
  }

  @MainActor @Test func pullProblemsDuringTyping() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("pull")
    let editor = model.editor
    let service = model.languageService
    // Document diagnostics include related.py. The independent workspace pull adds closed.py.
    let closed = root.appendingPathComponent("closed.py")
    for _ in 0..<300
    where editor.diagnostics.isEmpty
      || service.problems.items(closed, language: "python").isEmpty
    {
      try await Task.sleep(for: .milliseconds(15))
    }
    try #require(service.problems.totals.errors == 3)
    let url = try #require(model.document?.url)
    let id = try #require(model.filteredProblems.first { $0.url == url }?.id)
    model.selectedProblem = id
    model.onlyCurrentProblems = true
    editor.insertText("🌊 ", replacementRange: NSRange(location: 0, length: 0))
    #expect(model.filteredProblems.first?.item.range.start.character == 3)
    #expect(editor.diagnostic(at: 3)?.problem.provisional == true)
    #expect(service.problems.entries["python"]?[url]?.resultID == nil)
    #expect(service.problems.totals.errors == 3)
    editor.insertText("", replacementRange: NSRange(location: 0, length: 3))
    for _ in 0..<200 where editor.diagnostics.first?.problem.provisional != false {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(editor.diagnostic(at: 0)?.problem.provisional == false)
    #expect(model.selectedProblem == id && model.filteredProblems.first?.id == id)
    #expect(service.problems.entries["python"]?[url]?.resultID == "A")
    await service.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func failedPresentationRefresh() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("reject-presentation")
    let editor = model.editor
    for _ in 0..<250 where editor.semanticTokens.isEmpty || editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    model.onlyCurrentProblems = true
    try #require(!editor.semanticTokens.isEmpty && !editor.diagnostics.isEmpty)
    editor.insertText("3", replacementRange: NSRange(location: 9, length: 0))
    #expect(!editor.semanticTokens.isEmpty && !editor.diagnostics.isEmpty)
    for _ in 0..<250 where !editor.semanticTokens.isEmpty || !editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(editor.semanticTokens.isEmpty && editor.diagnostics.isEmpty)
    #expect(model.filteredProblems.isEmpty)
    #expect(model.languageService.ready)
    await model.languageService.shutdown()
  }
}
