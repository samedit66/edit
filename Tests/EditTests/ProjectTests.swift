import AppKit
import Foundation
import Testing

@testable import edit

struct ProjectTests {
  let root: URL
  let file: URL
  init() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true
    ).resolvingSymlinksInPath()
    file = root.appendingPathComponent("notes/server.txt")
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("Привет\r\n🌊port\n".utf8).write(to: file)
  }
  func cleanup() { try? FileManager.default.removeItem(at: root) }
  @Test func launch() throws {
    defer { cleanup() }
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
    let t = try Target(file.path + ":2:3")
    #expect(t.point == Position(line: 2, column: 3))
    #expect(t.file == file)
    #expect(t.root.path == root.path)
    #expect(try Target(root.path).file == nil)
  }
  @Test @MainActor func foldersFirstAtEachLevel() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    for path in ["Sources", "notes/zebra", "notes/archive"] {
      try FileManager.default.createDirectory(
        at: root.appendingPathComponent(path), withIntermediateDirectories: true)
    }
    for path in ["apple.txt", "README.md", "notes/file10.txt", "notes/file2.txt"] {
      try Data().write(to: root.appendingPathComponent(path))
    }
    let model = Workspace(root: root)
    model.entries = Entry.list(root)
    #expect(model.visibleEntries.map(\.path) == ["notes", "Sources", "apple.txt", "README.md"])
    model.reveal(file)
    #expect(
      model.visibleEntries.map(\.path) == [
        "notes", "notes/archive", "notes/zebra", "notes/file2.txt", "notes/file10.txt",
        "notes/server.txt", "Sources", "apple.txt", "README.md",
      ])
  }
  @Test func search() throws {
    defer { cleanup() }
    let other = root.appendingPathComponent("secret.bin")
    try Data([0] + "port".utf8).write(to: other)
    #expect(throws: EditError.self) { try Document(other) }
    let entries = Entry.list(root)
    #expect(entries.count == 3)
    #expect(entries.first?.folder == true)
    #expect(entries.first { $0.url == file }?.score("srv", caseSensitive: false) != nil)
    let names = Hit.search(entries, query: "secret", content: false, active: nil, draft: "")
    #expect(names.map(\.item.url) == [other])
    let hits = Hit.search(entries, query: "port", content: true, active: nil, draft: "")
    #expect(hits.count == 1)
    let config = root.appendingPathComponent("config")
    try Data("port".utf8).write(to: config)
    let all = Hit.search(Entry.list(root), query: "port", content: true, active: nil, draft: "")
    #expect(Set(all.map(\.item.url)) == [file, config])
    #expect(hits.first?.line == 2 && hits.first?.column == 2)
  }
  @Test func searchCase() {
    defer { cleanup() }
    let entry = Entry(url: file, folder: false, path: "Notes/server.txt")
    func matches(_ query: String, _ mode: SearchCase = .smart, text: Bool = false) -> [Hit] {
      Hit.search(
        [entry], query: query, content: text, active: file, draft: "привет Привет Мир",
        searchCase: mode)
    }
    #expect(matches("notes/srv").count == 1)
    #expect(matches("notes/srv", .match).isEmpty)
    #expect(matches("Srv").isEmpty)
    #expect(matches("Srv", .ignore).count == 1)
    #expect(matches("NOTES/srv").isEmpty)
    #expect(matches("NOTES/srv", .ignore).count == 1)
    #expect(matches("привет", text: true).first?.column == 1)
    #expect(matches("Привет", text: true).first?.column == 8)
    #expect(matches("Привет", .ignore, text: true).first?.column == 1)
    #expect(matches("мир", .match, text: true).isEmpty)
  }
  @Test func unicode() throws {
    defer { cleanup() }
    let text = try Document(file).text
    let pos = Position(line: 2, column: 2)
    #expect(pos.offset(in: text) == 10)
    #expect(Position.at(10, in: text) == pos)
  }
  @Test func concurrentSave() throws {
    defer { cleanup() }
    var doc = try Document(file)
    try doc.save("новый текст")
    #expect(try Document(file).text == "новый текст")
    try Data("external".utf8).write(to: file, options: .atomic)
    #expect(throws: EditError.self) { try doc.save("draft") }
    #expect(try Document(file).text == "external")
  }
  @Test func invalidUTF8() throws {
    defer { cleanup() }
    try Data([0xff]).write(to: file)
    #expect(throws: EditError.self) { try Document(file) }
  }
}

@Test func treeKeepsRootSpellingForTemporaryFiles() throws {
  let root = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent(
    UUID().uuidString, isDirectory: true)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let file = root.appendingPathComponent("notes.txt")
  try Data().write(to: file)
  let entry = try #require(Entry.list(root).first)
  #expect(entry.url == file)
  #expect(entry.path == "notes.txt")
  #expect(entry.depth == 0)
}

extension ProjectTests {
  @Test @MainActor func closeFileReturnsToProject() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    model.open(file, at: Position(line: 2, column: 2))
    let expanded = model.expanded
    model.editor.string = "updated"
    model.textDidChange(Notification(name: NSText.didChangeNotification))
    model.search.update("server")

    model.closeFile()

    #expect(try Document(file).text == "updated")
    #expect(model.document == nil)
    #expect(model.editor.string.isEmpty)
    #expect(model.position == Position())
    #expect(!model.dirty)
    #expect(model.search.query.isEmpty)
    #expect(model.root == root)
    #expect(model.expanded == expanded)
  }

  @Test @MainActor func navigateResults() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    try Data("port\n🌊port\n".utf8).write(to: file)
    let model = Workspace(root: root)
    let toolbar = ProjectToolbar(model: model)
    let field = NSSearchField()
    func send(_ command: Selector) {
      #expect(toolbar.control(field, textView: model.editor, doCommandBy: command))
    }
    func waitForHits() async throws {
      for _ in 0..<100 where model.search.searching { try await Task.sleep(for: .milliseconds(20)) }
      try #require(model.search.results.count == 2)
    }
    model.entries = Entry.list(root)
    model.search.setScope(.text)
    model.search.update("PORT")
    let item = toolbar.toolbar(
      NSToolbar(identifier: "test"), itemForItemIdentifier: .init("search"),
      willBeInsertedIntoToolbar: true)
    let button = try #require(item?.view?.subviews.compactMap { $0 as? NSPopUpButton }.first)
    button.selectItem(withTitle: "Ignore Case")
    #expect(button.sendAction(button.action, to: button.target))
    #expect(model.search.searchCase == .ignore)
    try await waitForHits()
    send(#selector(NSResponder.moveDown(_:)))
    send(#selector(NSResponder.moveDown(_:)))
    #expect(model.search.selectedIndex == 1)
    #expect(model.document == nil)
    send(#selector(NSResponder.moveUp(_:)))
    #expect(model.search.selectedIndex == 0)
    send(#selector(NSResponder.moveDown(_:)))
    send(#selector(NSResponder.insertNewline(_:)))
    #expect(model.document?.url == file)
    #expect(model.position == Position(line: 2, column: 2))
    #expect(model.editor.selectedRange() == NSRange(location: 7, length: 0))
    #expect(model.search.query.isEmpty)
    model.search.setScope(.files)
    model.search.update("s")
    try await waitForHits()
    send(#selector(NSResponder.moveDown(_:)))
    model.search.update("ser")
    #expect(model.search.selectedIndex == 0)
    send(#selector(NSResponder.cancelOperation(_:)))
    #expect(model.search.query.isEmpty)
    #expect(model.position == Position(line: 2, column: 2))
  }
}
