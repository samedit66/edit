import AppKit
import LanguageServer

// Numbered stops, defaults, choices and the final $0. Reject unsupported
// transformations rather than leaking snippet syntax into a source file.
struct Snippet {
  var text = ""
  var stops: [NSRange] = []

  init?(_ source: String, enabled: Bool) {
    guard enabled else {
      text = source
      return
    }
    var input = source[...]
    var fields: [Int: NSRange] = [:]
    var choices: [Int: String] = [:]
    while let ch = input.popFirst() {
      if ch == "\\", let next = input.first, "\\$}".contains(next) {
        text.append(input.removeFirst())
        continue
      }
      guard ch == "$" else {
        text.append(ch)
        continue
      }
      let braces = input.first == "{"
      if braces { input.removeFirst() }
      let digits = input.prefix(while: { $0.isNumber })
      guard let number = Int(digits) else { return nil }
      input.removeFirst(digits.count)
      var value = choices[number] ?? ""
      if braces {
        if input.first == ":" || input.first == "|" {
          let choice = input.removeFirst() == "|"
          value = ""
          var first = true
          while let next = input.first, next != "}" {
            input.removeFirst()
            if next == "\\", let escaped = input.popFirst() {
              if first { value.append(escaped) }
            } else if choice && (next == "," || next == "|") {
              first = false
            } else if next == "$" {
              return nil
            } else if first {
              value.append(next)
            }
          }
        }
        guard input.popFirst() == "}" else { return nil }
      }
      if fields[number] == nil {
        fields[number] = NSRange(location: text.utf16.count, length: value.utf16.count)
        choices[number] = value
      }
      text += value
    }
    let final = fields.removeValue(forKey: 0)
    stops = fields.keys.sorted().compactMap { fields[$0] }
    if !stops.isEmpty || final != nil {
      stops.append(final ?? NSRange(location: text.utf16.count, length: 0))
    }
  }
}

struct SnippetSession {
  var stops: [NSRange]
  var index = 0
  var current: NSRange { stops[index] }

  mutating func update(_ range: NSRange, length: Int) -> Bool {
    let field = current
    guard range.location >= field.location, NSMaxRange(range) <= NSMaxRange(field) else {
      return false
    }
    let delta = length - range.length
    for i in stops.indices where i != index && stops[i].location >= NSMaxRange(field) {
      stops[i].location += delta
    }
    stops[index].length += delta
    return true
  }
}

struct CompletionEdits {
  struct Change {
    let range: NSRange
    let text: String
  }
  let changes: [Change]
  let stops: [NSRange]
  let selection: NSRange

  init?(_ item: CompletionItem, in source: String, prefix: NSRange) {
    var index: LineIndex?
    let utf16 = source as NSString
    // Empty NSRanges can bridge to Swift even between a surrogate pair.
    func valid(_ range: NSRange) -> Bool {
      guard range.location >= 0, range.length >= 0, range.location <= utf16.length,
        range.length <= utf16.length - range.location
      else { return false }
      for offset in [range.location, NSMaxRange(range)] where offset < utf16.length {
        if UTF16.isTrailSurrogate(utf16.character(at: offset)) { return false }
      }
      return true
    }
    guard valid(prefix) else { return nil }
    func span(_ value: LSPRange?) -> NSRange? {
      if index == nil { index = LineIndex(source) }
      guard let value, let result = index?.range(value, strict: true), valid(result) else {
        return nil
      }
      return result
    }
    var primary = prefix
    if let edit = item.textEdit {
      guard let range = span(edit.range ?? edit.replace),
        range.location <= NSMaxRange(prefix), NSMaxRange(prefix) <= NSMaxRange(range)
      else { return nil }
      if edit.range == nil {
        guard let insert = span(edit.insert), insert.location == range.location,
          insert.length <= range.length,
          NSMaxRange(prefix) <= NSMaxRange(insert)
        else { return nil }
      }
      primary = range
    }
    if item.textEdit == nil && prefix.length > 0 {
      let suffix = NSRange(location: NSMaxRange(prefix), length: utf16.length - NSMaxRange(prefix))
      let identifier = CharacterSet.alphanumerics.union(.nonBaseCharacters).union(
        CharacterSet(charactersIn: "_"))
      let end = utf16.rangeOfCharacter(from: identifier.inverted, range: suffix).location
      primary.length = (end == NSNotFound ? utf16.length : end) - prefix.location
    }
    lazy var crlf = source.contains("\r\n")
    func normalize(_ text: String) -> String {
      text.contains("\n") && crlf
        ? text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(
          of: "\n", with: "\r\n") : text
    }
    guard
      let snippet = Snippet(
        normalize(item.textEdit?.newText ?? item.insertText ?? item.label),
        enabled: item.insertTextFormat == 2)
    else { return nil }
    var edits = [Change(range: primary, text: snippet.text)]
    var start = primary.location
    for edit in item.additionalTextEdits ?? [] {
      guard let range = span(edit.range) else { return nil }
      let text = normalize(edit.newText)
      edits.append(Change(range: range, text: text))
      if NSMaxRange(range) <= primary.location { start += text.utf16.count - range.length }
    }
    edits.sort { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
    for (a, b) in zip(edits, edits.dropFirst()) {
      if NSMaxRange(a.range) > b.range.location || a.range == b.range { return nil }
    }
    // AppKit undo expects distinct edit locations. An import may start at
    // the same offset as the identifier on the very first line.
    if let i = edits.firstIndex(where: {
      $0.range.location == primary.location && $0.range.length == 0
    }),
      primary.length > 0
    {
      let leading = edits.remove(at: i)
      edits[i] = Change(range: primary, text: leading.text + snippet.text)
    }
    changes = edits
    stops = snippet.stops.map { NSRange(location: start + $0.location, length: $0.length) }
    selection = stops.first ?? NSRange(location: start + snippet.text.utf16.count, length: 0)
  }
}

extension TextEditor {
  @discardableResult func applyCompletion(_ plan: CompletionEdits) -> Bool {
    guard isEditable, let storage = textStorage else { return false }
    breakUndoCoalescing()
    guard
      shouldChangeText(
        inRanges: plan.changes.map { NSValue(range: $0.range) },
        replacementStrings: plan.changes.map(\.text))
    else { return false }
    storage.beginEditing()
    for change in plan.changes.reversed() {
      storage.replaceCharacters(in: change.range, with: change.text)
    }
    storage.endEditing()
    setSelectedRange(plan.selection)
    didChangeText()
    breakUndoCoalescing()
    scrollRangeToVisible(plan.selection)
    return true
  }
}
