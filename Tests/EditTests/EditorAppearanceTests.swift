import AppKit
import SwiftUI
import Testing

@testable import edit

@Test func searchAppearanceSettings() {
  for query in ["wrap lines", "show whitespace", "tabs", "selection"] {
    #expect(SettingsSection.appearance.matches(query))
  }
}

extension ProjectTests {
  @MainActor @Test func toggleWrapping() throws {
    defer { cleanup() }
    let source = String(repeating: "abc ", count: 100) + "\nlast"
    try Data(source.utf8).write(to: file)
    let model = Workspace(root: root)
    model.open(file)
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 410, 240), styleMask: .titled, backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    window.contentView = scroll
    editor.isVerticallyResizable = true
    scroll.documentView = editor
    editor.watchViewport(scroll.contentView)
    let layout = try #require(editor.layoutManager)
    let container = try #require(editor.textContainer)
    let selection = NSRange(location: 393, length: 2)
    editor.setSelectedRange(selection)
    for wrap in [true, false, true, false] {
      editor.configureWrapping(wrap, in: scroll)
      scroll.layoutSubtreeIfNeeded()
      layout.ensureLayout(for: container)
      #expect(container.widthTracksTextView == wrap)
      #expect(scroll.hasHorizontalScroller == !wrap)
      #expect(editor.isHorizontallyResizable == !wrap)
      #expect(editor.selectedRange() == selection)
      #expect(editor.string == source && !model.dirty)
      let start = editor.anchor(at: 0)
      let end = editor.anchor(at: 395)
      if wrap {
        #expect(end.y > start.y)
        #expect(scroll.contentView.bounds.minX == 0)
        #expect(editor.frame.width <= scroll.contentSize.width + 1)
      } else {
        #expect(start.y == end.y)
        #expect(editor.frame.width > end.x)
        editor.scrollRangeToVisible(selection)
        #expect(scroll.contentView.bounds.minX > 0)
      }
      var numbers = [Int]()
      editor.enumerateLineNumbers(in: editor.bounds) { number, _ in numbers.append(number) }
      #expect(numbers == [1, 2])
    }
    editor.string = "short"
    layout.ensureLayout(for: container)
    scroll.layoutSubtreeIfNeeded()
    #expect(editor.frame.width >= scroll.contentSize.width)
    #expect(editor.frame.height == scroll.contentSize.height)
    #expect(editor.frame.width <= scroll.contentSize.width + 1)
  }

  @MainActor @Test func whitespaceMarkers() throws {
    defer { cleanup() }
    let source = "🌊 a\tb  \r\n x"
    try Data(source.utf8).write(to: file)
    let model = Workspace(root: root)
    model.open(file)
    let editor = model.editor
    editor.frame = NSMakeRect(0, 0, 480, 280)
    let layout = try #require(editor.layoutManager)
    let container = try #require(editor.textContainer)
    layout.ensureLayout(for: container)
    func marks() -> [Int] {
      var offsets = [Int]()
      editor.enumerateWhitespace(in: editor.bounds) { index, tab, point in
        offsets.append(index)
        #expect(tab == (index == 4))
        let cell = layout.boundingRect(
          forGlyphRange: NSRange(location: layout.glyphIndexForCharacter(at: index), length: 1),
          in: container)
        #expect(abs(point.x - editor.textContainerOrigin.x - cell.minX) < 1)
      }
      return offsets
    }
    #expect(editor.whitespaceMode == .selection)
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    #expect(marks().isEmpty)
    editor.setSelectedRange(NSRange(location: 3, length: 4))
    #expect(marks() == [4, 6])
    editor.whitespaceMode = .always
    #expect(marks() == [2, 4, 6, 7, 10])
    editor.whitespaceMode = .never
    #expect(marks().isEmpty)
    #expect(editor.string == source && !model.dirty)
    #expect(editor.selectedRange() == NSRange(location: 3, length: 4))
  }
}

extension ProjectTests {
  @MainActor @Test func appearanceInWindow() async throws {
    defer { cleanup() }
    let source = String(repeating: "word ", count: 180)
    try Data(source.utf8).write(to: file)
    let model = Workspace(root: root)
    model.open(file)
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 500, 250), styleMask: [.titled, .resizable], backing: .buffered,
      defer: false)
    let host = NSHostingView(
      rootView: Editor(editor: editor, wrapLines: false, whitespace: .always))
    window.contentView = host
    defer { window.orderOut(nil) }
    window.orderFront(nil)
    try await Task.sleep(for: .milliseconds(100))
    let scroll = try #require(editor.enclosingScrollView)
    #expect(editor.whitespaceMode == .always)
    #expect(editor.frame.width > 1000)
    var marks = 0
    editor.enumerateWhitespace(in: editor.visibleRect) { _, _, _ in marks += 1 }
    #expect(marks > 0 && marks < 20)
    model.move(Position(column: 750))
    #expect(scroll.contentView.bounds.minX > 0)
    var scrolled = [Int]()
    editor.enumerateWhitespace(in: editor.visibleRect) { index, _, _ in scrolled.append(index) }
    #expect(!scrolled.isEmpty && scrolled.allSatisfy { $0 > 600 })
    host.rootView = Editor(editor: editor, wrapLines: true, whitespace: .never)
    try await Task.sleep(for: .milliseconds(100))
    #expect(editor.whitespaceMode == .never)
    #expect(abs(editor.frame.width - scroll.contentSize.width) < 1)
    #expect(scroll.contentView.bounds.minX == 0)
    #expect(editor.selectedRange().location == 749)
    host.rootView = Editor(editor: editor, wrapLines: false, whitespace: .selection)
    try await Task.sleep(for: .milliseconds(100))
    #expect(editor.whitespaceMode == .selection)
    #expect(scroll.contentView.bounds.minX > 0)
    editor.string = "a"
    window.setContentSize(NSSize(width: 750, height: 230))
    try await Task.sleep(for: .milliseconds(100))
    #expect(abs(editor.frame.width - scroll.contentSize.width) < 1)
    editor.string = String(repeating: "a", count: 50)
    window.setContentSize(NSSize(width: 320, height: 230))
    try await Task.sleep(for: .milliseconds(100))
    #expect(editor.frame.width > editor.anchor(at: 49).x)
  }
}

extension ProjectTests {
  @MainActor @Test func wrappingWithHints() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 600, 300), styleMask: .titled, backing: .buffered, defer: false)
    let scroll = NSScrollView(frame: window.contentView!.bounds)
    window.contentView = scroll
    scroll.documentView = editor
    editor.whitespaceMode = .always
    for _ in 0..<250 where editor.inlays.window == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    for wrap in [true, false, true] {
      editor.configureWrapping(wrap, in: scroll)
      let boxes = editor.inlays.boxes(editor)
      #expect(boxes.count == 3)
      var offsets = [Int]()
      editor.enumerateWhitespace(in: editor.bounds) { i, _, p in
        offsets.append(i)
        #expect(!boxes.contains { $0.1.contains(p) })
      }
      #expect(offsets == [5, 7])
      #expect(editor.string == "alpha = 2" && !model.dirty)
    }
    await model.languageService.shutdown()
  }
}
