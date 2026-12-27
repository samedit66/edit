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
