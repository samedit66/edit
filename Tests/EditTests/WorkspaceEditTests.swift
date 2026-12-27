import AppKit
import LanguageServer
import Testing

@testable import edit

@Test func textEditPlan() throws {
  typealias Change = TextEditPlan.Change
  let source = "🌊abc\r\n"
  let add = Change(range: NSRange(location: 2, length: 0), text: "a")
  let replace = Change(range: NSRange(location: 2, length: 3), text: "xyz")
  let plan = try #require(
    TextEditPlan(changes: [add, Change(range: add.range, text: "b"), replace], in: source))
  #expect(plan.applying(to: source) == "🌊abxyz\r\n")
  #expect(plan.position(5) == 7)
  #expect(TextEditPlan(changes: [replace, replace], in: source) == nil)
  #expect(
    TextEditPlan(changes: [Change(range: NSRange(location: 1, length: 0), text: "")], in: source)
      == nil)
  #expect(TextEditPlan.normalize("x\n", crlf: true) == "x\r\n")
}
