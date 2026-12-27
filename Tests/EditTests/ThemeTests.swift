import AppKit
import Testing

@testable import edit

@Test @MainActor func switchingThemesPreservesEditingState() {
  _ = NSApplication.shared
  let editor = TextEditor()
  editor.isRichText = false
  editor.string = "Hello, мир"
  let selection = NSRange(location: 7, length: 3)
  editor.setSelectedRange(selection)
  for theme in [Theme.icy, .violet, .icy] {
    editor.apply(theme)
    #expect(editor.string == "Hello, мир")
    #expect(editor.selectedRange() == selection)
    #expect(editor.textColor == NSColor(theme.text))
    #expect(editor.backgroundColor == NSColor(theme.background))
    #expect(editor.insertionPointColor == NSColor(theme.cursor))
    #expect(editor.selectedTextAttributes[.backgroundColor] as? NSColor == NSColor(theme.selection))
  }
}

@Test @MainActor func fontChangesPreserveSelectionAndPersist() throws {
  _ = NSApplication.shared
  let suite = UUID().uuidString
  let settings = try #require(UserDefaults(suiteName: suite))
  defer { settings.removePersistentDomain(forName: suite) }
  let root = FileManager.default.temporaryDirectory
  let model = Workspace(root: root, preferences: settings)
  let editor = model.editor
  #expect(editor.font?.fontName == "FiraCode-Regular")
  #expect(NSFont(name: "FiraCode-Bold", size: 13) != nil)
  editor.string = "hello -> мир"
  let selection = NSRange(location: 9, length: 3)
  editor.setSelectedRange(selection)
  model.resizeFont(by: 2)
  #expect(editor.font?.pointSize == 18)
  #expect(Workspace(root: root, preferences: settings).fontSize == 18)
  model.resizeFont(to: 24)
  #expect(editor.font?.pointSize == 24)
  #expect(settings.integer(forKey: "fontSize") == 24)
  model.resizeFont(by: 100)
  #expect(model.fontSize == 36)
  model.resizeFont(by: -100)
  #expect(model.fontSize == 10)
  model.resetFont()
  #expect(editor.font?.pointSize == 16)
  #expect(editor.string == "hello -> мир")
  #expect(editor.selectedRange() == selection)
  #expect(!model.dirty)
}

@Test @MainActor func fontMenuShortcuts() throws {
  _ = NSApplication.shared
  let suite = UUID().uuidString
  let settings = try #require(UserDefaults(suiteName: suite))
  defer { settings.removePersistentDomain(forName: suite) }
  let model = Workspace(root: FileManager.default.temporaryDirectory, preferences: settings)
  let menu = NSMenu()
  model.addFontCommands(to: menu)
  for (key, code, size) in [("=", 24, 17), ("+", 24, 18), ("-", 27, 17), ("0", 29, 16)] {
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero,
        modifierFlags: key == "+" ? [.command, .shift] : .command, timestamp: 0,
        windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
        isARepeat: false, keyCode: UInt16(code)))
    #expect(menu.performKeyEquivalent(with: event))
    #expect(model.fontSize == size)
  }
}
