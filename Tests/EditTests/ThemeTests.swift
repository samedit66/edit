import AppKit
import ElixirPlugin
import Testing

@testable import edit

@Test @MainActor func switchingThemesPreservesEditingState() {
  _ = NSApplication.shared
  let editor = TextEditor()
  editor.isRichText = false
  editor.string = "Hello, мир"
  let selection = NSRange(location: 7, length: 3)
  editor.setSelectedRange(selection)
  for theme in Theme.allCases + [.icy] {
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

@Test @MainActor func elixirThemeStyles() async throws {
  _ = NSApplication.shared
  let editor = TextEditor()
  editor.string = #"Worker.run(:ok, text: "hello", stream: true)"#
  let storage = try #require(editor.textStorage)
  func attributes(_ token: String) -> [NSAttributedString.Key: Any] {
    storage.attributes(
      at: (editor.string as NSString).range(of: token).location, effectiveRange: nil)
  }
  editor.highlighting.update(editor, syntax: ElixirSyntax(), registry: .builtins, typing: false)
  for _ in 0..<100 where attributes("run")[.obliqueness] == nil {
    try await Task.sleep(for: .milliseconds(10))
  }
  let selection = NSRange(location: 7, length: 3)
  editor.setSelectedRange(selection)
  for theme in Theme.allCases + [.icy] {
    editor.apply(theme)
    for token in [":ok", "text:", "true"] {
      #expect(attributes(token)[.foregroundColor] as? NSColor == NSColor(theme.atom))
    }
    #expect(attributes("hello")[.foregroundColor] as? NSColor == NSColor(theme.stringLiteral))
    #expect(attributes("Worker")[.obliqueness] == nil)
    #expect(attributes("run")[.obliqueness] != nil)
    let font = try #require(attributes("run")[.font] as? NSFont)
    #expect(font.fontName == (theme == .monochromator ? "FiraCode-Bold" : "FiraCode-Regular"))
    #expect(editor.selectedRange() == selection)
  }
}
