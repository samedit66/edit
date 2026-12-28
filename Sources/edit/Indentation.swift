import AppKit
import LanguageServer

struct Indentation: Equatable {
  let spaces: Bool
  let size: Int
  let width: Int

  struct Detection: Equatable {
    let spaces: Bool
    let size: Int?
  }

  // Sample once per load. Changes in indentation are better evidence than
  // absolute widths, which often include several nesting levels.
  static func detect(_ source: String) -> Detection? {
    var tabs = 0
    var spaces = 0
    var previous = 0
    var votes = [Int: Int]()
    let sample = String(decoding: source.utf8.prefix(65536), as: UTF8.self)
    for line in sample.split(maxSplits: 500, whereSeparator: \.isNewline).prefix(500) {
      let prefix = line.prefix { $0 == " " || $0 == "\t" }
      guard prefix.count != line.count else { continue }
      if prefix.first == "\t" {
        tabs += 1
        previous = 0
        continue
      }
      guard !prefix.contains("\t") else { continue }
      let depth = prefix.count
      if depth > 0 { spaces += 1 }
      let delta = abs(depth - previous)
      previous = depth
      if (1...8).contains(delta) { votes[delta, default: 0] += 1 }
    }
    if tabs >= 2 && tabs >= 2 * spaces { return Detection(spaces: false, size: nil) }
    guard spaces >= 2, spaces >= 2 * tabs, let best = votes.max(by: { $0.value < $1.value }),
      best.value >= 2, best.value * 2 > votes.values.reduce(0, +)
    else { return nil }
    return Detection(spaces: true, size: best.key)
  }

  var options: FormattingOptions { FormattingOptions(tabSize: size, insertSpaces: spaces) }

  func columns(_ text: Substring) -> Int {
    text.reduce(0) { column, c in column + (c == "\t" ? width - column % width : 1) }
  }

  func padding(from column: Int, to end: Int) -> String {
    var position = column
    var result = ""
    if !spaces {
      while position + width - position % width <= end {
        result.append("\t")
        position += width - position % width
      }
    }
    return result + String(repeating: " ", count: end - position)
  }

  func shift(_ source: NSString, selection: NSRange, backwards: Bool) -> TextEditPlan {
    let range = source.lineRange(for: selection)
    var changes = [TextEditPlan.Change]()
    var start = range.location
    repeat {
      let line = source.lineRange(for: NSRange(location: start, length: 0))
      let text = source.substring(with: line)
      let prefix = text.prefix { $0 == " " || $0 == "\t" }
      let column = columns(prefix)
      let target = backwards ? max(0, column - size) : column + size
      let replacement = padding(from: 0, to: target)
      if replacement != prefix {
        changes.append(
          .init(range: NSRange(location: start, length: prefix.count), text: replacement))
      }
      start = NSMaxRange(line)
    } while start < NSMaxRange(range)
    return TextEditPlan(ordered: changes)
  }
}

extension TextEditor {
  func deleteIndentation() -> Bool {
    let caret = selectedRange()
    guard let workspace, isEditable, !hasMarkedText(), selectedRanges.count == 1,
      caret.length == 0, caret.location > 0
    else { return false }
    let text = string as NSString
    let previous = text.character(at: caret.location - 1)
    guard previous == 32 || previous == 9 else { return false }
    let start = text.lineRange(for: caret).location
    guard start < caret.location else { return false }
    let range = NSRange(location: start, length: caret.location - start)
    let prefix = text.substring(with: range)
    guard prefix.allSatisfy({ $0 == " " || $0 == "\t" }) else { return false }
    let indent = workspace.indentation
    let column = indent.columns(prefix[...])
    let target = (column - 1) / indent.size * indent.size
    // Keep existing mixed indentation up to the target, splitting only a crossing tab.
    var kept = 0
    var position = 0
    for character in prefix {
      let next = position + (character == "\t" ? indent.width - position % indent.width : 1)
      if next > target { break }
      kept += 1
      position = next
    }
    let removed = NSRange(location: start + kept, length: range.length - kept)
    super.insertText(String(repeating: " ", count: target - position), replacementRange: removed)
    return true
  }

  func updateTabStops() {
    guard let workspace else { return }
    let style = NSMutableParagraphStyle()
    style.tabStops = []
    let font = Typography.font(workspace.fontSize)
    style.defaultTabInterval =
      (" " as NSString).size(withAttributes: [.font: font]).width
      * CGFloat(workspace.indentation.width)
    defaultParagraphStyle = style
    typingAttributes[.paragraphStyle] = style
    if let storage = textStorage {
      storage.addAttribute(
        .paragraphStyle, value: style, range: NSRange(location: 0, length: storage.length))
    }
    inlays.layout(self)
    needsDisplay = true
  }

  func shiftIndentation(backwards: Bool) {
    guard let workspace, isEditable, !hasMarkedText() else { return }
    let text = string as NSString
    let range = selectedRange()
    let indent = workspace.indentation
    if range.length == 0 && !backwards {
      let start = text.lineRange(for: range).location
      let before = text.substring(with: NSRange(location: start, length: range.location - start))
      let column = indent.columns(before[...])
      let end = column + indent.size - column % indent.size
      // A new level may complete a hard tab that was previously only spaces.
      if !indent.spaces && before.allSatisfy({ $0 == " " || $0 == "\t" }) {
        insertText(
          indent.padding(from: 0, to: end),
          replacementRange: NSRange(location: start, length: range.location - start))
      } else {
        insertText(indent.padding(from: column, to: end), replacementRange: range)
      }
      return
    }
    let plan = indent.shift(text, selection: range, backwards: backwards)
    guard !plan.changes.isEmpty else { return }
    let start = plan.position(range.location)
    applyTextChanges(
      plan.changes,
      selection: NSRange(location: start, length: plan.position(NSMaxRange(range)) - start))
  }

  func continueLine(_ newline: String) {
    let text = string as NSString
    let range = selectedRange()
    let start = text.lineRange(for: range).location
    let before = text.substring(with: NSRange(location: start, length: range.location - start))
    let indent = before.prefix { $0 == " " || $0 == "\t" }
    insertText(newline + indent, replacementRange: range)
  }
}
