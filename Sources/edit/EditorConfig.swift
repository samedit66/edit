import Foundation
import LanguageServer

struct EditorConfig: Equatable {
  private(set) var values = [String: String]()
  private(set) var origins = [String: URL]()

  // Merge properties before deriving defaults. An unset property must also
  // forget the file that supplied it.
  mutating func merge(_ pairs: [String: String], from url: URL) {
    for (key, value) in pairs {
      values[key] = value == "unset" ? nil : value
      origins[key] = value == "unset" ? nil : url
    }
  }

  private func columns(_ key: String) -> Int? {
    guard let value = values[key], let n = Int(value), (1...1024).contains(n) else { return nil }
    return n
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

struct EditorConfigResolver {
  private struct File {
    let modified: Date?
    let root: Bool
    let properties: [String: String]

    init(text: String, modified: Date?, path: String) {
      self.modified = modified
      var isRoot = false
      var pairs = [String: String]()
      var active: Bool?
      for raw in text.dropFirst(text.first == "\u{FEFF}" ? 1 : 0).split(whereSeparator: \.isNewline)
      {
        let line = raw.trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty, line.first != "#", line.first != ";" else { continue }
        if line.first == "[", line.last == "]" {
          let glob = String(line.dropFirst().dropLast())
          active =
            glob.utf8.count <= 4096 && glob.count <= 1024
            && EditorConfigGlob(glob, path: path).matches
        } else if let equal = line.firstIndex(of: "=") {
          let key = line[..<equal].trimmingCharacters(in: .whitespaces).lowercased()
          let value = line[line.index(after: equal)...].trimmingCharacters(in: .whitespaces)
            .lowercased()
          if active == nil && key == "root" { isRoot = value == "true" }
          if active == true { pairs[key] = value }
        }
      }
      root = isRoot
      properties = pairs
    }
  }

  private var target: URL?
  private var files = [URL: File]()

  mutating func resolve(_ url: URL) -> EditorConfig {
    if url != target {
      target = url
      files.removeAll()
    }
    var directory = url.deletingLastPathComponent()
    var path = url.lastPathComponent
    var chain = [(URL, File)]()
    while true {
      let config = directory.appendingPathComponent(".editorconfig", isDirectory: false)
      if let info = try? config.resourceValues(forKeys: [
        .contentModificationDateKey, .isRegularFileKey,
      ]),
        info.isRegularFile == true
      {
        if files[config] == nil || files[config]?.modified != info.contentModificationDate {
          files[config] = (try? String(contentsOf: config, encoding: .utf8)).map {
            File(text: $0, modified: info.contentModificationDate, path: path)
          }
        }
        if let file = files[config] {
          chain.append((config, file))
          if file.root { break }
        }
      } else {
        files[config] = nil
      }
      if directory.path == "/" { break }
      path = directory.lastPathComponent + "/" + path
      directory.deleteLastPathComponent()
    }
    var result = EditorConfig()
    for (url, file) in chain.reversed() { result.merge(file.properties, from: url) }
    return result
  }
}
