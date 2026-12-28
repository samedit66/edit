import AppKit

extension TextEditPlan {
  // Servers often replace the whole buffer. Keep unchanged lines out of undo
  // and review. Bound the diff cost for large generated files.
  static func replacement(from source: String, to result: String) -> Self {
    func lines(_ text: String) -> [Substring] {
      var start = text.startIndex
      var parts = [Substring]()
      for i in text.indices where text[i].isNewline {
        let end = text.index(after: i)
        parts.append(text[start..<end])
        start = end
      }
      if start != text.endIndex { parts.append(text[start...]) }
      return parts
    }
    let old = lines(source)
    let new = lines(result)
    var a = 0
    var b = old.count
    var d = new.count
    var offset = 0
    while a < min(b, d), old[a].utf8.elementsEqual(new[a].utf8) {
      offset += old[a].utf16.count
      a += 1
    }
    while b > a, d > a, old[b - 1].utf8.elementsEqual(new[d - 1].utf8) {
      b -= 1
      d -= 1
    }
    var edits = [Change]()
    var i = a
    var j = a
    func replace(_ end: Int, _ finish: Int) {
      if i == end && j == finish { return }
      let length = old[i..<end].reduce(0) { $0 + $1.utf16.count }
      edits.append(
        Change(range: NSRange(location: offset, length: length), text: new[j..<finish].joined()))
      offset += length
      i = end
      j = finish
    }
    if b + d - 2 * a <= 2000 {
      let diff = new[a..<d].difference(from: old[a..<b]) { $0.utf8.elementsEqual($1.utf8) }
      let removed = Set(
        diff.removals.compactMap {
          if case .remove(let n, _, _) = $0 { return n + a }
          return nil
        })
      let inserted = Set(
        diff.insertions.compactMap {
          if case .insert(let n, _, _) = $0 { return n + a }
          return nil
        })
      while i < b || j < d {
        var x = i
        var y = j
        while removed.contains(x) { x += 1 }
        while inserted.contains(y) { y += 1 }
        replace(x, y)
        guard i < b && j < d else { break }
        offset += old[i].utf16.count
        i += 1
        j += 1
      }
    }
    replace(b, d)
    return Self(ordered: edits)
  }

  func mapSelection(_ range: NSRange, in source: String) -> NSRange {
    let value = source as NSString
    func map(_ point: Int, end: Bool) -> Int {
      var delta = 0
      for edit in changes {
        let r = edit.range
        if point < r.location || (end && point == r.location) { break }
        if point < NSMaxRange(r) {
          let old = value.substring(with: r) as NSString
          let relative = point - r.location
          let prefix = old.substring(to: relative)
          let count = prefix.unicodeScalars.lazy.filter { !$0.properties.isWhitespace }.count
          var index = 0
          var seen = 0
          let beforeSpace =
            relative < old.length
            && (CharacterSet.whitespacesAndNewlines as NSCharacterSet).characterIsMember(
              old.character(at: relative))
          for scalar in edit.text.unicodeScalars {
            if seen == count && (end || beforeSpace || !scalar.properties.isWhitespace) { break }
            if !scalar.properties.isWhitespace { seen += 1 }
            index += scalar.utf16.count
          }
          return r.location + delta + index
        }
        delta += edit.text.utf16.count - r.length
      }
      return point + delta
    }
    let start = map(range.location, end: false)
    return NSRange(
      location: start,
      length: range.length == 0 ? 0 : max(0, map(NSMaxRange(range), end: true) - start))
  }
}

extension TextEditor {
  func applyPlan(_ plan: TextEditPlan, selection: NSRange? = nil) throws {
    let selection = selection ?? plan.mapSelection(selectedRange(), in: string)
    completions.dismiss(reset: true)
    keepScroll()
    defer { restoreScroll() }
    guard applyTextChanges(plan.changes, selection: selection) else {
      throw RefactorError("Cannot edit this document")
    }
  }
}
