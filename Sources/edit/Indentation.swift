import AppKit
import LanguageServer

struct Indentation: Equatable {
  let spaces: Bool
  let size: Int
  let width: Int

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
