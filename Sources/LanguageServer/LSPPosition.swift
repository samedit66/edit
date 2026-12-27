import Foundation

package struct LSPPosition: Codable, Hashable, Sendable {
  package let line: Int
  package let character: Int
}

package struct LSPRange: Codable, Hashable, Sendable {
  package let start: LSPPosition
  package let end: LSPPosition
  package init(start: LSPPosition, end: LSPPosition) {
    self.start = start
    self.end = end
  }
}

package struct LineIndex {
  private var starts = [0]
  private var ends: [Int] = []

  package init(_ text: String) {
    var previousCR = false
    for (i, unit) in text.utf16.enumerated() {
      if unit == 10 && previousCR {
        starts[starts.count - 1] = i + 1
      } else if unit == 10 || unit == 13 {
        ends.append(i)
        starts.append(i + 1)
      }
      previousCR = unit == 13
    }
    ends.append(text.utf16.count)
  }

  package var count: Int { starts.count }
  package func offset(_ p: LSPPosition) -> Int? {
    guard starts.indices.contains(p.line), p.character >= 0,
      p.character <= ends[p.line] - starts[p.line]
    else { return nil }
    return starts[p.line] + p.character
  }
  package func lines(around span: NSRange, padding: Int) -> LSPRange {
    let a = max(0, position(span.location).line - padding)
    let b = min(count - 1, position(NSMaxRange(span)).line + padding)
    return LSPRange(start: position(starts[a]), end: position(ends[b]))
  }
  package func position(_ offset: Int) -> LSPPosition {
    var low = 0
    var high = starts.count
    while low + 1 < high {
      let mid = (low + high) / 2
      if starts[mid] <= offset { low = mid } else { high = mid }
    }
    return LSPPosition(line: low, character: offset - starts[low])
  }

  package func range(_ range: LSPRange, strict: Bool = false) -> NSRange? {
    let start = range.start
    let end = range.end
    guard starts.indices.contains(start.line), starts.indices.contains(end.line),
      start.character >= 0, end.character >= 0,
      start.character <= ends[start.line] - starts[start.line]
    else { return nil }
    if strict && end.character > ends[end.line] - starts[end.line] { return nil }
    let a = starts[start.line] + start.character
    // Pyflakes includes the line terminator in the diagnostic's end column.
    let b = starts[end.line] + min(end.character, ends[end.line] - starts[end.line])
    guard a <= b else { return nil }
    return NSRange(location: a, length: b - a)
  }
}

struct ContentChange: Codable {
  let range: LSPRange?
  let text: String

  // Compare exact bytes, including changes between canonically equivalent spellings.
  static func incremental(from old: String, to new: String) -> Self {
    var a = old.startIndex
    var b = new.startIndex
    var x = old.endIndex
    var y = new.endIndex
    while a < x, b < y {
      let i = old.index(after: a)
      let j = new.index(after: b)
      guard old[a..<i].utf8.elementsEqual(new[b..<j].utf8) else { break }
      a = i
      b = j
    }
    while x > a, y > b {
      let i = old.index(before: x)
      let j = new.index(before: y)
      guard old[i..<x].utf8.elementsEqual(new[j..<y].utf8) else { break }
      x = i
      y = j
    }
    let index = LineIndex(old)
    return Self(
      range: LSPRange(
        start: index.position(a.utf16Offset(in: old)),
        end: index.position(x.utf16Offset(in: old))), text: String(new[b..<y]))
  }
}
