import AppKit
import LanguageServer
import Testing

@testable import edit

@Test func formatMapping() {
  let source = "head\n  return a+b\nmiddle\n🌊=1\nend\n"
  let new = "head\n    return a + b\nmiddle\n🌊 = 1\nend\n"
  let plan = TextEditPlan.replacement(from: source, to: new)
  #expect(plan.applying(to: source) == new)
  #expect(plan.changes.count == 2)
  let span = (source as NSString).range(of: "b\n")
  #expect(plan.mapSelection(span, in: source) == (new as NSString).range(of: "b\n"))
  for value in ["", "🌊", "a\n", "a\nb\n", "head\n", "h\r\n", "head\n🌊=1\nend\n"] {
    #expect(TextEditPlan.replacement(from: source, to: value).applying(to: source) == value)
  }
}

extension ProjectTests {
  @MainActor @Test(arguments: ["format", "formatNull"]) func formattingProtocol(_ mode: String)
    async throws
  {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture(mode)
    let service = model.languageService
    #expect(
      service.capabilities.formatting && service.capabilities.rangeFormatting
        && service.capabilities.onTypeFormatting)
    let options = FormattingOptions(tabSize: 2, insertSpaces: false)
    let all = try await service.format(nil, options: options)
    #expect((all == nil) == (mode == "formatNull"))
    let edits = try await service.format(NSRange(location: 1, length: 3), options: options)
    if mode == "format" {
      #expect(edits?.first?.range.start.character == 1)
      #expect(edits?.first?.range.end.character == 4)
    }
    await service.shutdown()
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("\"tabSize\": 2") && log.contains("\"insertSpaces\": false"))
    #expect(log.contains("shutdown null") && log.contains("exit null"))
  }
}
