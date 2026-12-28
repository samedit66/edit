import AppKit
import Testing

@testable import edit

extension ProjectTests {
  @Test @MainActor func unknownTextIsEditableImmediately() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let url = root.appendingPathComponent(".env")
    let original = "NAME=Привет\r\nN=1\r\n"
    try Data(original.utf8).write(to: url)
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(
      root: root, preferences: prefs, registry: ExtensionRegistry(directories: []))
    try model.start(Target(url.path + ":2:3"))
    #expect(model.unsupported == nil)
    #expect(model.language == nil)
    #expect(model.document?.format == nil)
    #expect(model.activeURL == url)
    #expect(model.editor.isSelectable)
    #expect(model.editor.usesFindBar)
    #expect(model.editor.string == original)
    #expect(model.position == Position(line: 2, column: 3))
    #expect(!model.dirty)
    #expect(try Data(contentsOf: url) == Data(original.utf8))

    let range = model.editor.selectedRange()
    #expect(model.canSave)
    #expect(model.editor.isEditable)
    model.editor.insertText("2", replacementRange: NSRange(location: range.location, length: 1))
    #expect(model.dirty)
    for _ in 0..<100 where model.dirty { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!model.dirty)
    #expect(try String(contentsOf: url, encoding: .utf8) == "NAME=Привет\r\nN=2\r\n")
    model.closeFile()
    model.open(url)
    #expect(model.canSave)
  }

  @Test @MainActor func fallbackChoices() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let url = root.appendingPathComponent("UnknownFormat")
    let model = Workspace(root: root)
    model.open(file)
    for data in [Data([0xff]), Data([65, 0, 66]), Data([1]), Data([127]), Data([194, 128])] {
      try data.write(to: url)
      model.open(url)
      #expect(!model.canSave)
      #expect(model.unsupported == url)
      model.cancelPreview()
      #expect(model.activeURL == file)
    }
    try Data().write(to: url)
    model.open(url)
    #expect(model.canSave)
    model.viewBytes()
    #expect(model.raw?.url == url)
    model.returnToText()
    #expect(model.editor.string.isEmpty)
    model.open(file)
    #expect(model.editor.isEditable)
    #expect(model.canSave)
  }

  @Test @MainActor func unknownTextDiskChanges() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let url = root.appendingPathComponent("notes.log")
    try Data("old".utf8).write(to: url)
    let model = Workspace(root: root)
    model.open(url)
    try Data("latest".utf8).write(to: url, options: .atomic)
    model.checkDisk()
    #expect(model.editor.isEditable)
    #expect(model.editor.string == "latest")
    model.editor.insertText("local", replacementRange: NSRange(location: 0, length: 6))
    try Data("external".utf8).write(to: url, options: .atomic)
    model.save()
    #expect(model.dirty)
    #expect(model.warning != nil)
    #expect(model.editor.string == "local")
    #expect(try String(contentsOf: url, encoding: .utf8) == "external")
  }

  @Test @MainActor func largeUnknownFileNeedsManualCheck() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let url = root.appendingPathComponent("large.log")
    try Data(repeating: 65, count: 8 * 1024 * 1024 + 1).write(to: url)
    let model = Workspace(root: root)
    model.open(url)
    #expect(model.needsTextCheck)
    #expect(try Document(url, format: nil).original.count == Document.automaticTextLimit + 1)
    #expect(!model.canSave)
    try Data("updated".utf8).write(to: url)
    await model.checkText()
    #expect(model.canSave)
    #expect(!model.needsTextCheck)
    #expect(model.editor.string == "updated")
  }

  @Test @MainActor func languagePersistsAcrossReopen() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: suite))
    defer { settings.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: settings)
    let url = root.appendingPathComponent("script")
    try Data("echo".utf8).write(to: url)
    model.open(url)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 500),
      styleMask: [.titled], backing: .buffered, defer: false)
    let scroll = NSScrollView()
    window.contentView = scroll
    scroll.documentView = model.editor
    model.editor.insertText(" hi", replacementRange: NSRange(location: 4, length: 0))
    let caret = model.editor.selectedRange()
    model.selectLanguage(model.registry.resolve(root.appendingPathComponent("example.md")))
    #expect(model.canPreview)
    model.switchView(preview: true)
    model.selectLanguage(model.registry.resolve(root.appendingPathComponent("example.sh")))
    #expect(!model.showingPreview)
    #expect(model.dirty)
    #expect(model.document?.format == nil)
    #expect(model.language?.manifest.name == "Shell")
    #expect(model.editor.selectedRange() == caret)
    model.viewBytes()
    #expect(model.raw?.data == Data("echo hi".utf8))
    #expect(!model.canSave)
    #expect(model.canReturnToText)
    scroll.documentView = nil
    model.returnToText()
    scroll.documentView = model.editor
    #expect(model.language?.manifest.name == "Shell")
    #expect(model.editor.selectedRange() == caret)
    window.undoManager?.undo()
    #expect(model.editor.string == "echo")
    window.undoManager?.redo()
    #expect(model.editor.string == "echo hi")
    model.closeFile()
    model.open(url)
    #expect(model.language?.manifest.name == "Shell")
    #expect(model.editor.string == "echo hi")
    model.open(file)
    #expect(model.language?.manifest.name == "Text")
    model.selectLanguage(nil)
    #expect(model.language == nil)
    #expect(model.document?.format?.manifest.name == "Text")

    let reopened = Workspace(root: root, preferences: settings)
    try reopened.start(Target(url.path))
    #expect(reopened.language?.manifest.name == "Shell")
    reopened.open(file)
    #expect(reopened.language == nil)
    #expect(reopened.hasLanguageOverride)
    reopened.resetLanguage()
    #expect(!reopened.hasLanguageOverride)
    #expect(reopened.language?.manifest.name == "Text")
    reopened.closeFile()
    reopened.open(file)
    #expect(reopened.language?.manifest.name == "Text")
  }

  @Test @MainActor func languageIsScopedToPathAndAvailablePlugins() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let suite = UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: suite))
    defer { settings.removePersistentDomain(forName: suite) }
    let model = Workspace(root: root, preferences: settings)
    let other = root.appendingPathComponent(file.lastPathComponent)
    try Data("# Hello".utf8).write(to: other)
    model.open(file)
    model.selectLanguage(model.registry.resolve(root.appendingPathComponent("example.md")))
    model.open(other)
    #expect(!model.hasLanguageOverride)
    #expect(!model.canPreview)
    let empty = Workspace(
      root: root, preferences: settings, registry: ExtensionRegistry(directories: []))
    empty.open(file)
    #expect(empty.language == nil)
    #expect(empty.canSave)
    model.open(file)
    #expect(model.canPreview)
    #expect(model.document?.format?.manifest.name == "Text")
  }
}
