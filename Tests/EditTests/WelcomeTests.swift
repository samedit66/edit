import AppKit
import SwiftUI
import Testing

@testable import edit

extension ProjectTests {
  @Test @MainActor func finderOpensOnlyInEmptyWelcomeWindow() throws {
    defer { cleanup() }
    let app = NSApplication.shared
    let delegate = Delegate()
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: false)
    let other = root.appendingPathComponent("another file.txt")
    try Data().write(to: other)
    delegate.application(app, open: [file])
    #expect(delegate.model.activeURL == file)
    #expect(delegate.model.root == file.deletingLastPathComponent())
    #expect(try !delegate.openInWelcomeWindow(other))
    #expect(delegate.model.activeURL == file)
  }

  @Test @MainActor func finderPreservesDraftAndWaitingLaunch() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let welcome = Delegate()
    try welcome.model.newDraft()
    defer { welcome.model.discardDraft() }
    #expect(try !welcome.openInWelcomeWindow(file))
    #expect(welcome.model.isDraft)

    let message = root.appendingPathComponent("COMMIT_EDITMSG")
    try Data().write(to: message)
    let waiting = Delegate(target: try Target(message.path), wait: true)
    #expect(try !waiting.openInWelcomeWindow(file))
    #expect(waiting.model.waitedFile == message)
    #expect(try waiting.model.launch(Target(message.path)))
    #expect(try !waiting.openInWelcomeWindow(file))
    #expect(waiting.model.atLaunchFile)
  }

  @Test @MainActor func temporaryDraft() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer { prefs.removePersistentDomain(forName: root.lastPathComponent) }
    let model = Workspace(root: root, preferences: prefs, hasProject: false)
    model.create()
    defer { model.discardDraft() }
    let temporary = try #require(model.activeURL)
    #expect(model.isDraft)
    #expect(!model.hasProject)
    #expect(model.recentFiles.isEmpty)
    model.editor.insertText("First", replacementRange: NSRange(location: 0, length: 0))
    for _ in 0..<60 where model.dirty { try await Task.sleep(for: .milliseconds(50)) }
    #expect(try Document(temporary).text == "First")
    model.editor.insertText(" draft", replacementRange: NSRange(location: 5, length: 0))
    #expect(throws: CocoaError.self) { try model.saveDraft(to: file) }
    #expect(model.activeURL == temporary)
    #expect(model.editor.string == "First draft")
    let saved = file.deletingLastPathComponent().appendingPathComponent("saved.md")
    try model.saveDraft(to: saved)
    #expect(!FileManager.default.fileExists(atPath: temporary.path))
    #expect(model.hasProject && !model.isDraft)
    #expect(model.root == saved.deletingLastPathComponent())
    #expect(model.activeURL == saved)
    #expect(model.recentFiles == [saved])
    #expect(try Document(saved).text == "First draft")
  }

  @Test @MainActor func discardAndOpenInParent() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root, hasProject: false)
    try model.newDraft()
    let temporary = try #require(model.activeURL)
    model.discardDraft()
    #expect(!FileManager.default.fileExists(atPath: temporary.path))
    #expect(model.activeURL == nil)
    #expect(!model.hasProject)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: false)
    model.sidebar = false
    try model.start(Target(file.path, useGitRoot: false))
    #expect(model.hasProject && model.sidebar)
    #expect(model.root == file.deletingLastPathComponent())
    #expect(model.activeURL == file)
  }

  @Test @MainActor func renameAndCreateFolder() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    let parent = file.deletingLastPathComponent()
    try model.makeFolder(named: "Archive", in: parent)
    #expect(model.expanded.contains(parent))
    #expect(FileManager.default.fileExists(atPath: parent.appendingPathComponent("Archive").path))
    #expect(throws: CocoaError.self) { try model.makeFolder(named: "../escape", in: parent) }
    model.open(file)
    model.editor.insertText("New ", replacementRange: NSRange(location: 0, length: 0))
    let existing = parent.appendingPathComponent("existing.txt")
    try Data("keep".utf8).write(to: existing)
    #expect(throws: CocoaError.self) { try model.renameFile(file, to: "existing.txt") }
    #expect(try Document(existing).text == "keep")
    #expect(model.activeURL == file)
    #expect(throws: CocoaError.self) { try model.renameFile(file, to: "../outside.txt") }
    try model.renameFile(file, to: "renamed.md")
    let next = parent.appendingPathComponent("renamed.md")
    #expect(model.activeURL == next)
    #expect(try Document(next).text.hasPrefix("New "))
    #expect(!model.recentFiles.contains(file))
    #expect(!FileManager.default.fileExists(atPath: file.path))
    model.waitedFile = next
    #expect(!model.canManage(next))
  }
  @Test @MainActor func welcomeToolbar() async throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root, hasProject: false)
    let toolbar = ProjectToolbar(model: model)
    let window = ProjectWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 540),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.titlebarAppearsTransparent = true
    toolbar.install(on: window)
    let view = NSHostingView(
      rootView: EditWindow(model: model, toolbar: toolbar, closeWindow: {}, cancelSession: {}))
    window.contentView = view
    defer { window.close() }
    view.layoutSubtreeIfNeeded()
    #expect(window.toolbar == nil)
    try model.newDraft()
    defer { model.discardDraft() }
    view.layoutSubtreeIfNeeded()
    #expect(window.toolbar == nil)
    model.discardDraft()
    try model.start(Target(file.path, useGitRoot: false))
    for _ in 0..<50 where window.toolbar == nil {
      try await Task.sleep(for: .milliseconds(20))
      view.layoutSubtreeIfNeeded()
    }
    #expect(window.toolbar != nil)
  }
}
