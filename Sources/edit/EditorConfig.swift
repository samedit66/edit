import Foundation
import LanguageServer

extension EditorConfig {
  private func columns(_ key: String) -> Int? {
    guard let value = values[key], let n = Int(value), (1...1024).contains(n) else { return nil }
    return n
  }

  var hasIndentationRules: Bool {
    fixesStyle || columns("indent_size") != nil || values["indent_size"] == "tab"
      || columns("tab_width") != nil
  }

  var fixesStyle: Bool { ["tab", "space"].contains(values["indent_style"] ?? "") }
  func fixesSize(spaces: Bool) -> Bool {
    columns("indent_size") != nil
      || (columns("tab_width") != nil && (values["indent_size"] == "tab" || !spaces))
  }

  func indentation(defaults: FormattingOptions) -> Indentation {
    let spaces: Bool
    switch values["indent_style"] {
    case "tab": spaces = false
    case "space": spaces = true
    default: spaces = defaults.insertSpaces
    }
    let size = columns("indent_size")
    let width = columns("tab_width") ?? size ?? defaults.tabSize
    let useTab = values["indent_size"] == "tab" || (!spaces && size == nil)
    return Indentation(
      spaces: spaces, size: useTab ? width : size ?? defaults.tabSize, width: width)
  }

  var maxLineLength: Int? {
    guard let value = values["max_line_length"], let n = Int(value), n > 0 else { return nil }
    return n
  }

  var utf8BOM: Bool? {
    switch values["charset"] {
    case "utf-8-bom": true
    case "utf-8": false
    default: nil
    }
  }

  var newline: String? {
    switch values["end_of_line"] {
    case "lf": "\n"
    case "cr": "\r"
    case "crlf": "\r\n"
    default: nil
    }
  }

  func cleanup(_ source: String) -> TextEditPlan {
    let trim = values["trim_trailing_whitespace"] == "true"
    let final = values["insert_final_newline"].flatMap(Bool.init)
    let eol = newline
    var changes = [TextEditPlan.Change]()
    guard !source.isEmpty, trim || final != nil || eol != nil else {
      return TextEditPlan(ordered: [])
    }
    var offset = 0
    var trailing = 0
    var firstBreak: String?
    var lastContent = 0
    for character in source {
      let length = character.utf16.count
      if character == "\r\n" || character == "\n" || character == "\r" {
        if firstBreak == nil { firstBreak = String(character) }
        let replacement = eol ?? String(character)
        if trailing > 0 || replacement != String(character) {
          changes.append(
            .init(
              range: NSRange(location: offset - trailing, length: trailing + length),
              text: replacement))
        }
        trailing = 0
      } else if trim && character.isWhitespace {
        trailing += length
      } else {
        trailing = 0
        lastContent = offset + length
      }
      offset += length
    }
    if final == false && lastContent < offset {
      while let last = changes.last, last.range.location >= lastContent { changes.removeLast() }
      changes.append(
        .init(range: NSRange(location: lastContent, length: offset - lastContent), text: ""))
    } else {
      let append = final == true && lastContent > 0 && lastContent == offset - trailing
      if trailing > 0 || append {
        changes.append(
          .init(
            range: NSRange(location: offset - trailing, length: trailing),
            text: append ? eol ?? firstBreak ?? "\n" : ""))
      }
    }
    return TextEditPlan(ordered: changes)
  }
}
