import AppKit
import LanguageServer
import Testing

@testable import edit

@Test func textEditPlan() throws {
  typealias Change = TextEditPlan.Change
  let source = "🌊abc\r\n"
  let add = Change(range: NSRange(location: 2, length: 0), text: "a")
  let replace = Change(range: NSRange(location: 2, length: 3), text: "xyz")
  let plan = try #require(
    TextEditPlan(changes: [add, Change(range: add.range, text: "b"), replace], in: source))
  #expect(plan.applying(to: source) == "🌊abxyz\r\n")
  #expect(plan.position(5) == 7)
  #expect(TextEditPlan(changes: [replace, replace], in: source) == nil)
  #expect(
    TextEditPlan(changes: [Change(range: NSRange(location: 1, length: 0), text: "")], in: source)
      == nil)
  #expect(TextEditPlan.normalize("x\n", crlf: true) == "x\r\n")
}

extension ProjectTests {
  @MainActor @Test func workspaceTransaction() async throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    let other = root.appendingPathComponent("second.txt")
    try Data("two".utf8).write(to: other)
    model.open(file)
    model.editor.insertText("draft", replacementRange: NSRange(location: 0, length: 0))
    let original = try Data(contentsOf: file)
    let e =
      #"{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"XX"}"#
    func request(_ url: URL) throws -> WorkspaceEdit {
      try JSONDecoder().decode(
        WorkspaceEdit.self,
        from: Data(
          #"{"changes":{"\#(file.absoluteString)":[\#(e)],"\#(url.absoluteString)":[\#(e)]}}"#.utf8)
      )
    }
    let batch = try await model.prepareEdits(request(other))
    #expect(batch.needsPreview)
    let preview = try #require(batch.files.first.map(EditExcerpt.lines))
    #expect(preview.first?.number == 1)
    #expect(preview.first?.after.hasPrefix("XXdraft") == true)
    #expect(preview.first?.before.hasPrefix("draft") == true)
    #expect(throws: (any Error).self) {
      try batch.write { if $0 == 1 { throw EditError.conflict } }
    }
    #expect(try Data(contentsOf: file) == original)
    try Data("external".utf8).write(to: other)
    #expect(throws: (any Error).self) { try model.applyEdits(batch) }
    #expect(try Data(contentsOf: file) == original)
    try Data("two".utf8).write(to: other)
    try model.applyEdits(batch)
    #expect(model.editor.string.hasPrefix("XXdraft"))
    #expect(try String(contentsOf: other, encoding: .utf8) == "XXtwo")
    #expect(!model.dirty)
    try model.replayProjectEdit()
    #expect(model.editor.string.hasPrefix("draft"))
    #expect(try String(contentsOf: other, encoding: .utf8) == "two")
    try model.replayProjectEdit()
    #expect(model.editor.string.hasPrefix("XXdraft"))
    try Data("external".utf8).write(to: other)
    #expect(throws: (any Error).self) { try model.replayProjectEdit() }
    #expect(model.editor.string.hasPrefix("XXdraft"))
    #expect(try String(contentsOf: other, encoding: .utf8) == "external")
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func renameLocal() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("rename")
    let service = model.languageService
    #expect(try await service.prepareRename(at: 2) == "alpha")
    let edits = try await service.rename(at: 2, to: "beta")
    model.editor.setSelectedRange(NSRange(location: 2, length: 0))
    try await model.review(edits, title: "Rename")
    #expect(model.editor.string == "beta = 2")
    #expect(model.editor.selectedRange().location == 2)
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func quickFixResolve() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("actions")
    let service = model.languageService
    for _ in 0..<100 where model.editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    let actions = try await service.codeActions(NSRange(location: 0, length: 0))
    let fix = try #require(actions.first)
    #expect(fix.preferred)
    #expect(actions.last?.disabled != nil)
    let log = root.appendingPathComponent("events")
    #expect(try !String(contentsOf: log, encoding: .utf8).contains("codeAction/resolve"))
    let edits = try await service.actionEdit(fix)
    try await model.review(edits, title: fix.title)
    #expect(model.editor.string == "Alpha = 2")
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func organizeImportsCommand() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("actions")
    model.editor.organizeImports()
    for _ in 0..<150 where model.editor.refactor.busy {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(model.editor.string == "import os\nalpha = 2")
    await model.languageService.shutdown()
  }
}
