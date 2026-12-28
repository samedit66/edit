import Foundation

struct EditorConfig: Equatable {
  private(set) var values = [String: String]()
  private(set) var origins = [String: URL]()

  // The Core API reports unset explicitly. It cancels inheritance and
  // removes the origin from the editor's list of active settings.
  mutating func merge(_ pairs: [String: String], from url: URL) {
    for (key, value) in pairs {
      values[key] = value
      origins[key] = value == "unset" ? nil : url
    }
  }

  // The Core protocol expects implied properties as well as explicit ones.
  var resolvedProperties: [String: String] {
    var result = values
    if result["indent_style"] == "tab", result["indent_size"] == nil {
      result["indent_size"] = "tab"
    }
    if result["indent_size"] == "tab" {
      if let width = result["tab_width"] { result["indent_size"] = width }
    } else if result["tab_width"] == nil {
      result["tab_width"] = result["indent_size"]
    }
    return result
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
          var value = line[line.index(after: equal)...].trimmingCharacters(in: .whitespaces)
          if [
            "root", "indent_size", "indent_style", "end_of_line", "charset",
            "trim_trailing_whitespace", "insert_final_newline",
          ].contains(key) || value.lowercased() == "unset" {
            value = value.lowercased()
          }
          if active == nil && key == "root" { isRoot = value == "true" }
          if active == true { pairs[key] = value }
        }
      }
      root = isRoot
      properties = pairs
    }
  }

  private let filename: String
  init(filename: String = ".editorconfig") { self.filename = filename }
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
      let config = directory.appendingPathComponent(filename, isDirectory: false)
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
