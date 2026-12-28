import AppKit
import LanguageServer
import Testing

@testable import edit

extension ProjectTests {
  @MainActor @Test func projectPush() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("project")
    let service = model.languageService
    for _ in 0..<200 where model.editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    let url = root.appendingPathComponent("other.py")
    let item = try #require(service.problems.items(url, language: "python").first)
    #expect(item.tags == [1] && item.severity == 4 && item.code == "42")
    #expect(model.editor.diagnostics.first?.severity == 1)
    #expect(service.problems.count(root).errors == 1 && service.problems.totals.total == 2)
    #expect(model.filteredProblems.count == 2)
    model.problemLevels.remove(4)
    #expect(model.filteredProblems.count == 1)
    #expect(model.matchingProblems.count == 2)
    model.problemLevels.insert(4)
    model.problemFilter = "other.py"
    #expect(model.filteredProblems.count == 1)
    model.onlyCurrentProblems = true
    #expect(model.filteredProblems.isEmpty)
    model.problemFilter = "42"
    #expect(model.filteredProblems.count == 1)
    model.nextProblem()
    #expect(model.selectedProblem?.url == model.document?.url)
    service.select(nil)
    #expect(service.problems.totals.total == 0)
    #expect(service.problems.items(url, language: "python").isEmpty)
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func documentPull() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("pull")
    let service = model.languageService
    for _ in 0..<250 where model.editor.diagnostics.isEmpty {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(
      service.problems.items(root.appendingPathComponent("related.py"), language: "python").count
        == 1)
    let url = try #require(model.document?.url)
    service.refreshDiagnostics()
    for _ in 0..<250 where service.problems.entries["python"]?[url]?.resultID != "B" {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(service.problems.entries["python"]?[url]?.resultID == "B")
    #expect(model.editor.diagnostics.count == 1)
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func workspacePull() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("pull")
    let service = model.languageService
    let url = root.appendingPathComponent("closed.py")
    for _ in 0..<300 where service.problems.items(url, language: "python").isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(service.problems.items(url, language: "python").count == 1)
    #expect(model.editor.diagnostics.count == 1)
    await service.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func semanticLayers() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    for _ in 0..<250 where editor.semanticTokens.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    let layout = try #require(editor.layoutManager)
    #expect(editor.semanticTokens.first?.type == "class")
    for theme in Theme.allCases {
      editor.apply(theme)
      #expect(
        layout.temporaryAttribute(.foregroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil
      )
      #expect(
        layout.temporaryAttribute(.underlineColor, atCharacterIndex: 0, effectiveRange: nil) != nil)
    }
    model.languageService.semanticEnabled = false
    for _ in 0..<200 where !editor.semanticTokens.isEmpty {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(editor.semanticTokens.isEmpty && editor.string == "alpha = 2" && !model.dirty)
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func hintWindow() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let state = model.editor.inlays
    for _ in 0..<250 where state.window == nil { try await Task.sleep(for: .milliseconds(15)) }
    #expect(state.items.map(\.offset) == [5, 8])
    model.languageService.setHint(.types, enabled: false)
    for _ in 0..<250 where state.window == nil { try await Task.sleep(for: .milliseconds(15)) }
    #expect(state.items.map(\.offset) == [8])
    model.languageService.semanticEnabled = false
    let prefs = model.languageService.registry.preferences
    #expect(prefs.bool(forKey: "hide.types.python") && prefs.bool(forKey: "hideTokens.python"))
    #expect(!prefs.bool(forKey: "hide.types.elixir"))
    model.languageService.select(nil)
    #expect(state.items.isEmpty && state.window == nil)
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func inlineLayout() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 600, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = editor
    editor.setSelectedRange(NSRange(location: 0, length: 5))
    for _ in 0..<250 where editor.inlays.window == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    for size in [10, 16, 36] {
      editor.resizeText(to: size)
      let boxes = editor.inlays.boxes(editor)
      #expect(boxes.count == 3)
      for (part, rect) in boxes {
        #expect(rect.minX > editor.anchor(at: part.item.offset - 1).x)
        #expect(rect.maxX <= editor.anchor(at: part.item.offset).x)
      }
      #expect(
        editor.selectedRange() == NSRange(location: 0, length: 5) && editor.string == "alpha = 2")
    }
    #expect(!model.dirty)
    editor.insertText("s", replacementRange: NSRange(location: 5, length: 0))
    #expect(editor.string == "alphas = 2" && editor.inlays.items.isEmpty)
    window.undoManager?.undo()
    #expect(editor.string == "alpha = 2")
    await model.languageService.shutdown()
  }
}
extension ProjectTests {
  @MainActor @Test func hintActions() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 600, 300), styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = editor
    for _ in 0..<250 where editor.inlays.window == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    let (piece, rect) = try #require(editor.inlays.boxes(editor).first { $0.0.part == 1 })
    editor.scheduleDiagnostic(at: NSPoint(x: rect.midX, y: rect.midY))
    for _ in 0..<150 where editor.diagnosticTip == nil {
      try await Task.sleep(for: .milliseconds(15))
    }
    #expect(editor.diagnosticTip?.stringValue == "Integer")
    #expect(editor.hintMenu(piece).items.first?.title == "Insert Type Annotation")
    try await model.applyHint(piece.item.hint)
    #expect(editor.string == "alpha: int = 2")
    window.undoManager?.undo()
    #expect(editor.string == "alpha = 2")
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func refreshProjectFiles() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("project")
    model.refresh()
    for _ in 0..<150 where model.entries.isEmpty { try await Task.sleep(for: .milliseconds(15)) }
    let url = root.appendingPathComponent("other.py")
    let log = root.appendingPathComponent("events")
    for event in 1...3 {
      switch event {
      case 1: try Data("x = 0".utf8).write(to: url)
      case 2:
        try FileManager.default.setAttributes(
          [.modificationDate: Date.distantPast], ofItemAtPath: url.path)
      default: try FileManager.default.removeItem(at: url)
      }
      model.refresh()
      func received() throws -> Bool {
        for line in try String(contentsOf: log, encoding: .utf8).split(separator: "\n") {
          guard let marker = line.range(of: "workspace/didChangeWatchedFiles "),
            let data = try? JSONSerialization.jsonObject(
              with: Data(line[marker.upperBound...].utf8)) as? [String: Any],
            let changes = data["changes"] as? [[String: Any]]
          else { continue }
          if changes.contains(where: {
            $0["uri"] as? String == url.absoluteString && $0["type"] as? Int == event
          }) {
            return true
          }
        }
        return false
      }
      for _ in 0..<150 {
        if try received() { break }
        try await Task.sleep(for: .milliseconds(15))
      }
      #expect(try received(), "Missing file event \(event)")
      #expect(model.languageService.problems.items(url, language: "python").isEmpty)
    }
    await model.languageService.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test func scrollPresentation() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("visual")
    let editor = model.editor
    let window = NSWindow(
      contentRect: NSMakeRect(0, 0, 600, 300), styleMask: .titled, backing: .buffered, defer: false)
    defer { withExtendedLifetime(window) {} }
    let scroll = NSScrollView()
    window.contentView = scroll
    editor.setFrameSize(scroll.contentSize)
    scroll.documentView = editor
    editor.watchViewport(scroll.contentView)
    let text = String(repeating: "alpha = 2\n", count: 3500)
    editor.insertText(
      text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    editor.setSelectedRange(NSRange(location: 0, length: 0))
    editor.layoutManager?.ensureLayout(for: try #require(editor.textContainer))
    for target in [0, 32000, 1000] {
      editor.scrollRangeToVisible(NSRange(location: target, length: 1))
      func loaded() -> Bool {
        guard let hint = editor.inlays.items.first, let token = editor.semanticTokens.first else {
          return false
        }
        return abs(hint.offset - target) < 1100 && abs(token.range.location - target) < 1100
          && token.type == "parameter"
      }
      for _ in 0..<200 where !loaded() { try await Task.sleep(for: .milliseconds(15)) }
      #expect(loaded(), "Expected both features at \(target), visible \(editor.visibleRect)")
      #expect(editor.string == text)
    }
    await model.languageService.shutdown()
  }
}

@Test @MainActor func diagnosticTextAndMarkdown() {
  _ = NSApplication.shared
  for theme in Theme.allCases {
    let text = DocumentationRenderer.message(
      "Expected `int | float`, found `bool`\n*literal* `", theme: theme)
    #expect(text.string == "Expected int | float, found bool\n*literal* `")
    #expect(
      (text.attribute(.font, at: 9, effectiveRange: nil) as? NSFont)?.fontName
        == Typography.font(13).fontName)
    let docs = DocumentationRenderer.render(
      message: nil,
      contents: [
        .markdown("**Summary**\n---\n*text*\n```\n---\n```")
      ], theme: theme)
    #expect(docs.string == "Summary\ntext\n\n---")
  }
}
