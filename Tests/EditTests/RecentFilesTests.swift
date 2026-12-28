import AppKit
import Testing

@testable import edit

@Test func toolSettingsSearch() {
  for tab in ToolTab.allCases {
    #expect(SettingsSection.tools.matches(tab.rawValue))
    #expect(ToolTab.matching(tab.rawValue) == tab)
  }
  #expect(ToolTab.matching("  restart SERVER ") == .status)
  #expect(ToolTab.matching("revoke project trust") == .trust)
  #expect(ToolTab.matching("executable paths") == .project)
  #expect(ToolTab.matching("") == nil)
}

@Test func settingsSearch() {
  for query in ["project tools", "project formatter", "environment", "restart server"] {
    #expect(SettingsSection.tools.matches(query))
  }
  #expect(SettingsSection.allCases.filter { $0.matches("format on save") } == [.formatting])
  #expect(SettingsSection.allCases.filter { $0.matches("  Add FORMATTER ") } == [.formatting])
  #expect(SettingsSection.allCases.filter { $0.matches("hover") } == [.diagnostics])
  #expect(SettingsSection.allCases.allSatisfy { $0.matches("") })
}

extension ProjectTests {
  @MainActor @Test func recentSwitching() throws {
    _ = NSApplication.shared
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    let other = root.appendingPathComponent("server.txt")
    try Data("other".utf8).write(to: other)
    model.open(file)
    model.showRecentFiles()
    #expect(model.recentSelection == nil)
    model.move(Position(line: 2, column: 2))
    model.open(other)
    model.editor.insertText("!", replacementRange: NSRange(location: 0, length: 0))
    let before = model.navigation.back
    #expect(!model.handleRecentKey(48, modifiers: []))
    #expect(model.handleRecentKey(48, modifiers: .control))
    #expect(model.recentSelection?.index == 1)
    #expect(model.recentSelection?.releaseToOpen == true)
    #expect(model.handleRecentKey(53, modifiers: .control))
    model.acceptRecent()
    #expect(model.activeURL == other)
    #expect(model.navigation.back == before)
    #expect(model.dirty)
    model.showRecentFiles()
    #expect(model.recentSelection?.releaseToOpen == false)
    #expect(model.handleRecentKey(36, modifiers: []))
    #expect(model.activeURL == file)
    #expect(model.position == Position(line: 2, column: 2))
    #expect(try String(contentsOf: other, encoding: .utf8) == "!other")
    #expect(model.recentFiles == [file, other])
    model.goBack()
    #expect(model.recentFiles == [other, file])
    model.closeFile()
    model.showRecentFiles()
    model.acceptRecent()
    #expect(model.activeURL == other)
  }

  @MainActor @Test func recentOrderAndScope() throws {
    _ = NSApplication.shared
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    let files = (0..<31).map { root.appendingPathComponent("\($0).txt") }
    for url in files {
      try Data("test".utf8).write(to: url)
      model.open(url)
    }
    #expect(model.recentFiles.count == 30)
    #expect(model.handleRecentKey(48, modifiers: [.control, .shift]))
    #expect(model.recentSelection?.index == 29)
    #expect(model.handleRecentKey(125, modifiers: .control))
    #expect(model.recentSelection?.index == 0)
    #expect(model.handleRecentKey(126, modifiers: .control))
    #expect(model.recentSelection?.index == 29)
    try FileManager.default.removeItem(at: files[1])
    model.acceptRecent()
    #expect(model.activeURL == files[30])
    model.showRecentFiles()
    #expect(model.recentSelection?.files.contains(files[1]) == false)
    try model.start(Target(file.deletingLastPathComponent().path))
    #expect(model.recentFiles.isEmpty)
    #expect(model.recentSelection == nil)
  }

  @MainActor @Test func inactiveLanguageSettings() throws {
    _ = NSApplication.shared
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    let service = model.languageService
    let revision = service.revision
    service.select(nil, for: "python")
    service.setSemantic(false, for: "python")
    service.setHint(.types, enabled: false, for: "python")
    #expect(service.semanticEnabled)
    #expect(service.enabled(.types))
    #expect(!service.semanticEnabled(for: "python"))
    #expect(!service.enabled(.types, for: "python"))
    #expect(service.revision == revision)
    #expect(model.activeURL == file)
    let python = root.appendingPathComponent("test.py")
    try Data("x = 1".utf8).write(to: python)
    model.open(python)
    #expect(service.selected == nil)
    #expect(!service.semanticEnabled)
    #expect(!service.enabled(.types))
  }
}
