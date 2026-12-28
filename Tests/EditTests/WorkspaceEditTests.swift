import AppKit
import LanguageServer
import SwiftUI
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
    let bom = Data([0xef, 0xbb, 0xbf])
    let other = root.appendingPathComponent("second.txt")
    try (bom + Data("two".utf8)).write(to: other)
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
    await #expect(throws: (any Error).self) { try await model.applyEdits(batch) }
    #expect(try Data(contentsOf: file) == original)
    try (bom + Data("two".utf8)).write(to: other)
    try await model.applyEdits(batch)
    #expect(model.editor.string.hasPrefix("XXdraft"))
    #expect(try Data(contentsOf: other) == bom + Data("XXtwo".utf8))
    #expect(!model.dirty)
    try await model.replayProjectEdit()
    #expect(model.editor.string.hasPrefix("draft"))
    #expect(try Data(contentsOf: other) == bom + Data("two".utf8))
    try await model.replayProjectEdit()
    #expect(model.editor.string.hasPrefix("XXdraft"))
    try Data("external".utf8).write(to: other)
    await #expect(throws: (any Error).self) { try await model.replayProjectEdit() }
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

extension ProjectTests {
  @MainActor @Test func rejectStaleAndExternalEdits() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("rename")
    let active = try #require(model.document)
    let edit = try await model.languageService.rename(at: 2, to: "beta")
    let prepared = try await model.prepareEdits(edit)
    let outside = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
    try Data("outside".utf8).write(to: outside)
    defer { try? FileManager.default.removeItem(at: outside) }
    let link = root.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    #expect(throws: (any Error).self) { try WorkspaceEdits.checked(outside, root: root) }
    #expect(throws: (any Error).self) { try WorkspaceEdits.checked(link, root: root) }
    let payload =
      #"{"documentChanges":[{"textDocument":{"uri":"\#(active.url.absoluteString)","version":-1},"edits":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":5}},"newText":"beta"}]}]}"#
    let stale = try JSONDecoder().decode(WorkspaceEdit.self, from: Data(payload.utf8))
    #expect(throws: (any Error).self) {
      try WorkspaceEdits.prepare(
        stale, root: root, active: active, draft: active.text,
        revision: model.languageService.revision, registry: model.registry)
    }
    model.languageService.select(nil)
    await #expect(throws: (any Error).self) { try await model.applyEdits(prepared) }
    #expect(model.editor.string == "alpha = 2")
    await model.languageService.shutdown()
  }

  @MainActor @Test func quickFixHoverButton() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("actions")
    let editor = model.editor
    for _ in 0..<100 where editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 600, 350), styleMask: .titled, backing: .buffered, defer: false)
    let host = NSHostingView(
      rootView: Editor(editor: editor, wrapLines: false, whitespace: .never))
    window.contentView = host
    defer { withExtendedLifetime(window) {} }
    host.layoutSubtreeIfNeeded()
    let scroll = try #require(editor.enclosingScrollView)
    editor.layoutManager?.ensureLayout(for: try #require(editor.textContainer))
    editor.scheduleDiagnostic(at: editor.anchor(at: 0))
    for _ in 0..<100 where editor.diagnosticTip == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    let tip = try #require(editor.diagnosticTip)
    await tip.fixRequest?.value
    let button = try #require(tip.subviews.compactMap { $0 as? NSButton }.first)
    tip.layoutSubtreeIfNeeded()
    #expect(button.title == "Quick Fix…")
    #expect(button.tag == 0)
    #expect(tip.bounds.contains(button.frame))
    let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: scroll)
    #expect(scroll.contentView.hitTest(point) === button)
    #expect(!tip.scroll.frame.intersects(button.frame))
    let original = tip.stringValue
    let frame = tip.frame
    let diagnostics = editor.diagnostics
    editor.diagnostics = diagnostics
    #expect(editor.diagnosticTip === tip)
    editor.presentHover(
      issue: diagnostics.first,
      contents: [.markdown(String(repeating: "Long **description**\n", count: 100))],
      point: editor.anchor(at: 0), pinned: false)
    #expect(editor.diagnosticTip === tip)
    #expect(tip.stringValue == original)
    #expect(tip.frame == frame)
    #expect(tip.canToggleDocumentation)
    let docs = try #require(
      tip.subviews.compactMap { $0 as? NSButton }.first { $0.title == "Documentation" })
    for control in tip.subviews.compactMap({ $0 as? NSButton }) {
      let center = NSPoint(x: control.bounds.midX, y: control.bounds.midY)
      #expect(scroll.contentView.hitTest(control.convert(center, to: scroll)) === control)
    }
    docs.performClick(nil)
    #expect(tip.pinned)
    #expect(tip.stringValue.hasPrefix("Long description"))
    tip.page(up: false)
    #expect(tip.scroll.contentView.bounds.minY > 0)
    #expect(tip.scroll.contentView.bounds.minY < tip.scroll.contentSize.height)
    tip.page(up: true)
    #expect(tip.scroll.contentView.bounds.minY == 0)
    tip.body.scrollRangeToVisible(NSRange(location: tip.body.string.utf16.count, length: 0))
    #expect(tip.scroll.contentView.bounds.minY > 0)
    #expect(!tip.scroll.frame.intersects(button.frame))
    #expect(tip.bounds.contains(button.frame))
    editor.trackSymbol(at: .zero, modifiers: [])
    #expect(editor.diagnosticTip === tip)
    tip.toggleDocumentation()
    #expect(tip.stringValue == original)
    editor.hideDiagnostic()
    editor.showHover(at: 0)
    for _ in 0..<100 where editor.diagnosticTip == nil {
      try await Task.sleep(for: .milliseconds(10))
    }
    let pinned = try #require(editor.diagnosticTip)
    await pinned.fixRequest?.value
    #expect(pinned.pinned)
    #expect(pinned.subviews.contains { ($0 as? NSButton)?.title == "Quick Fix…" })
    editor.diagnostics = []
    #expect(editor.diagnosticTip == nil)
    await model.languageService.shutdown()
  }

  @MainActor
  @Test(
    arguments: [
      ("actionsEmpty", nil), ("actionsDisabled", nil), ("actionsIgnore", "Ignore…"),
      ("actionsMixed", "Quick Fix…"),
    ] as [(String, String?)])
  func hoverActionAvailability(_ mode: String, _ expected: String?) async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture(mode)
    let editor = model.editor
    editor.setFrameSize(NSSize(width: 720, height: 340))
    for _ in 0..<200 where editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    editor.showHover(at: 0)
    await editor.diagnosticDelay?.value
    let tip = try #require(editor.diagnosticTip)
    let request = try #require(tip.fixRequest)
    await request.value
    let buttons = tip.subviews.compactMap { $0 as? NSButton }.filter {
      !$0.isHidden && $0.isBordered
    }
    #expect(buttons.map(\.title) == (expected.map { [$0] } ?? []))
    #expect(!model.dirty)
    await model.languageService.shutdown()
  }

  @MainActor @Test func cancelHoverActions() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("actionsDelayed")
    let editor = model.editor
    editor.setFrameSize(NSSize(width: 720, height: 340))
    for _ in 0..<200 where editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(10))
    }
    editor.showHover(at: 0)
    await editor.diagnosticDelay?.value
    let tip = try #require(editor.diagnosticTip)
    let request = try #require(tip.fixRequest)
    let events = root.appendingPathComponent("events")
    for _ in 0..<200 {
      if try String(contentsOf: events, encoding: .utf8).contains("textDocument/codeAction") {
        break
      }
      try await Task.sleep(for: .milliseconds(10))
    }
    try #require(
      try String(contentsOf: events, encoding: .utf8).contains("textDocument/codeAction"))
    let button = try #require(tip.subviews.compactMap { $0 as? NSButton }.first)
    #expect(button.isHidden)
    editor.hideDiagnostic()
    await request.value
    #expect(request.isCancelled)
    #expect(button.isHidden)
    #expect(editor.diagnosticTip == nil)
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func undoLargeCodeAction() throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    let original = String(repeating: "header\n", count: 200) + "f(x)\n"
    try Data(original.utf8).write(to: file)
    model.open(file)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
      backing: .buffered, defer: false)
    let scroll = NSScrollView()
    window.contentView = scroll
    let editor = model.editor
    scroll.documentView = editor
    let span = (original as NSString).range(of: "f(x)")
    editor.setSelectedRange(span)
    let new = original.replacingOccurrences(of: "f(x)", with: "result = f(x)\nresult")
    let next = NSRange(location: span.location, length: 0)
    #expect(
      editor.applyTextChanges(
        [.init(range: NSRange(location: 0, length: original.utf16.count), text: new)],
        selection: next))
    window.undoManager?.undo()
    #expect(editor.string == original)
    #expect(editor.selectedRange() == span)
    window.undoManager?.redo()
    #expect(editor.string == new)
    #expect(editor.selectedRange() == next)
    window.undoManager?.undo()
    #expect(editor.selectedRange() == span)
  }
}
