import AppKit
import Testing

@testable import edit

@Test func autoSaveChoices() {
  let delays: [Duration?] = [.milliseconds(500), .seconds(1), .seconds(2), .seconds(5), nil]
  #expect(AutoSave.allCases.map(\.delay) == delays)
  for query in ["auto save", "autosave", "focus change"] {
    #expect(SettingsSection.appearance.matches(query))
  }
}

extension ProjectTests {
  @MainActor @Test func autoSavePreferences() throws {
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    #expect(model.autoSave == .oneSecond)
    for mode in AutoSave.allCases {
      model.autoSave = mode
      let reopened = Workspace(root: root, preferences: prefs)
      #expect(reopened.autoSave == mode)
    }
    prefs.set(-1, forKey: "autoSaveDelay")
    #expect(model.autoSave == .oneSecond)
  }

  @MainActor @Test func autoSaveReschedulesPendingChanges() async throws {
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    model.open(file)
    let original = try Data(contentsOf: file)
    model.autoSave = .halfSecond
    model.editor.insertText("A", replacementRange: NSRange(location: 0, length: 0))
    model.autoSave = .focusChange
    try await Task.sleep(for: .milliseconds(750))
    #expect(model.dirty)
    #expect(try Data(contentsOf: file) == original)
    model.autoSave = .halfSecond
    for _ in 0..<100 where model.dirty { try await Task.sleep(for: .milliseconds(30)) }
    #expect(!model.dirty)
    #expect(try Data(contentsOf: file) == Data("A".utf8) + original)
  }

  @MainActor @Test func autoSaveOnFocusChange() async throws {
    let prefs = try #require(UserDefaults(suiteName: root.lastPathComponent))
    defer {
      cleanup()
      prefs.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = Workspace(root: root, preferences: prefs)
    model.autoSave = .focusChange
    model.open(file)
    func edit(_ text: String) {
      model.editor.insertText(
        text, replacementRange: NSRange(location: 0, length: model.editor.string.utf16.count))
    }
    edit("focus")
    try await Task.sleep(for: .milliseconds(1200))
    #expect(model.dirty)
    model.save()
    #expect(try Document(file).text == "focus")
    edit("manual")
    model.saveExplicitly()
    #expect(try Document(file).text == "manual")
    edit("switch")
    let next = root.appendingPathComponent("next.txt")
    try Data().write(to: next)
    model.open(next)
    #expect(try Document(file).text == "switch")
    edit("close")
    #expect(model.finishLaunch())
    #expect(try Document(next).text == "close")
  }
}
