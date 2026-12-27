import Foundation
import LanguageServer

struct TextEditPlan: Sendable {
  struct Change: Sendable {
    let range: NSRange
    let text: String
  }
  let changes: [Change]
  init(ordered: [Change]) { changes = ordered }

  static func valid(_ range: NSRange, in source: NSString) -> Bool {
    guard range.location >= 0, range.length >= 0, range.location <= source.length,
      range.length <= source.length - range.location
    else { return false }
    for i in [range.location, NSMaxRange(range)] where i < source.length {
      if UTF16.isTrailSurrogate(source.character(at: i)) { return false }
    }
    return true
  }
  static func normalize(_ text: String, crlf: Bool) -> String {
    let lf = text.replacingOccurrences(of: "\r\n", with: "\n")
    return crlf ? lf.replacingOccurrences(of: "\n", with: "\r\n") : lf
  }
  init?(_ edits: [WorkspaceEdit.Edit], in source: String) {
    let lines = LineIndex(source)
    let crlf = source.contains("\r\n")
    var input = [Change]()
    for edit in edits {
      guard let range = lines.range(edit.range, strict: true) else { return nil }
      input.append(Change(range: range, text: Self.normalize(edit.newText, crlf: crlf)))
    }
    self.init(changes: input, in: source)
  }

  init?(changes input: [Change], in source: String) {
    let value = source as NSString
    var result = [Change]()
    // Stable sort preserves the server's order for insertions at one location.
    for edit in input.sorted(by: { $0.range.location < $1.range.location }) {
      guard Self.valid(edit.range, in: value) else { return nil }
      if let last = result.last {
        guard NSMaxRange(last.range) <= edit.range.location else { return nil }
        if last.range.location == edit.range.location {
          result[result.count - 1] = Change(range: edit.range, text: last.text + edit.text)
          continue
        }
      }
      result.append(edit)
    }
    changes = result
  }
  func applying(to source: String) -> String {
    let value = NSMutableString(string: source)
    for change in changes.reversed() {
      value.replaceCharacters(in: change.range, with: change.text)
    }
    return value as String
  }
  func position(_ offset: Int) -> Int {
    var delta = 0
    for change in changes {
      let r = change.range
      if offset < r.location { break }
      if offset < NSMaxRange(r) {
        return r.location + delta + min(offset - r.location, change.text.utf16.count)
      }
      delta += change.text.utf16.count - r.length
    }
    return offset + delta
  }
}
