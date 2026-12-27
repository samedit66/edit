import SwiftUI
import Testing

@testable import edit

extension ProjectTests {
  @Test @MainActor func firstOpenWithShiftedDocument() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: suite))
    defer { settings.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: settings)
    let url = root.appendingPathComponent("README.md")
    try Data(String(repeating: "# Heading\n", count: 100).utf8).write(to: url)
    model.open(url)

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
      styleMask: .titled, backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    window.contentView = scroll
    let editor = model.editor
    editor.frame = NSRect(x: 0, y: 0, width: 800, height: 3000)
    scroll.documentView = editor
    // Reproduce the frame left by AppKit when attaching a preloaded document.
    for offset in [0, 500] {
      editor.setFrameOrigin(NSPoint(x: 0, y: -984))
      editor.pendingScroll = .offset(CGFloat(offset))
      editor.restoreScroll()
      #expect(scroll.documentVisibleRect.minY == CGFloat(offset))
    }

    model.move(Position(line: 7))
    editor.pendingScroll = .offset(-2764)
    model.closeFile()
    let key = "location." + url.standardizedFileURL.resolvingSymlinksInPath().path
    let saved = try #require(settings.dictionary(forKey: key))
    #expect(saved["scroll"] as? Double == 0)
  }

  @Test @MainActor func fileLocationAcrossSessions() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: suite))
    defer { settings.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: settings)
    let other = root.appendingPathComponent("config")
    try Data("other".utf8).write(to: other)
    let point = Position(line: 2, column: 3)
    model.open(file)
    model.move(point)
    model.open(other)
    #expect(model.position == Position())
    model.move(Position(column: 4))
    model.closeFile()
    let reopened = Workspace(root: root, preferences: settings)
    try reopened.start(Target(other.path))
    #expect(reopened.position == Position(column: 4))
    let entry = Entry(url: file, folder: false, path: "notes/server.txt")
    reopened.select(Hit(item: entry))
    #expect(reopened.position == point)
    reopened.closeFile()
    reopened.select(Hit(item: entry, line: 1, column: 2, snippet: "Привет"))
    #expect(reopened.position == Position(column: 2))
    try reopened.start(Target(file.path + ":1:1"))
    #expect(reopened.position == Position())
    reopened.move(point)
    reopened.closeFile()
    try Data("x".utf8).write(to: file)
    reopened.open(file)
    #expect(reopened.position == Position(column: 2))
  }

  @Test @MainActor func scrollIndependentOfCaret() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: suite))
    defer { settings.removePersistentDomain(forName: suite) }
    try Data(String(repeating: "line\n", count: 500).utf8).write(to: file)
    let model = Workspace(root: root, preferences: settings)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 560),
      styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    let toolbar = ProjectToolbar(model: model)
    window.contentView = NSHostingView(
      rootView: EditWindow(model: model, toolbar: toolbar, closeWindow: {}, cancelSession: {}))
    defer { window.orderOut(nil) }
    window.orderFront(nil)
    model.open(file)
    try await Task.sleep(for: .milliseconds(200))
    let point = Position(line: 3, column: 2)
    model.move(point)
    let scroll = try #require(model.editor.enclosingScrollView)
    scroll.contentView.scroll(to: NSPoint(x: 0, y: 1750))
    scroll.reflectScrolledClipView(scroll.contentView)
    let y = scroll.contentView.bounds.minY
    #expect(y > 1000)
    model.closeFile()
    try await Task.sleep(for: .milliseconds(100))
    model.open(file)
    try await Task.sleep(for: .milliseconds(200))
    #expect(model.position == point)
    let restored = try #require(model.editor.enclosingScrollView)
    #expect(abs(restored.contentView.bounds.minY - y) < 1)
    let other = root.appendingPathComponent("note.txt")
    try Data("short".utf8).write(to: other)
    model.open(other)
    try await Task.sleep(for: .milliseconds(100))
    model.open(file)
    try await Task.sleep(for: .milliseconds(150))
    #expect(abs(restored.contentView.bounds.minY - y) < 1)
    model.viewBytes()
    try await Task.sleep(for: .milliseconds(100))
    model.returnToText()
    try await Task.sleep(for: .milliseconds(150))
    let source = try #require(model.editor.enclosingScrollView)
    #expect(abs(source.contentView.bounds.minY - y) < 1)
    model.closeFile()
    try model.start(Target(file.path + ":1"))
    try await Task.sleep(for: .milliseconds(150))
    #expect(model.position == Position())
    #expect(model.editor.enclosingScrollView?.contentView.bounds.minY == 0)
    try model.start(Target(file.path + ":400:2"))
    try await Task.sleep(for: .milliseconds(150))
    let caret = model.editor.firstRect(
      forCharacterRange: model.editor.selectedRange(), actualRange: nil)
    let visible = window.convertToScreen(model.editor.convert(model.editor.visibleRect, to: nil))
    #expect(visible.intersects(caret))
  }
}
