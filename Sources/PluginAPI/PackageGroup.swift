import Foundation

extension ToolContext {
  package var parents: [URL] {
    guard pins["root"] == nil, let index = folders.firstIndex(where: { $0.path == root.path })
    else { return [] }
    return Array(folders.dropFirst(index + 1))
  }
  package func belongs(to parent: URL, include: [String], exclude: [String] = []) -> Bool {
    let relative = root.pathComponents.dropFirst(parent.pathComponents.count).joined(separator: "/")
    func matches(_ pattern: String) -> Bool {
      let value = pattern.hasPrefix("./") ? String(pattern.dropFirst(2)) : pattern
      guard !value.contains("**") && !value.contains("{") else { return false }
      return fnmatch(value, relative, FNM_PATHNAME) == 0
    }
    return !exclude.contains(where: { $0.contains("**") || $0.contains("{") || matches($0) })
      && include.contains(where: matches)
  }
  /// Only simple literal TOML arrays. Unknown syntax never confirms membership.
  package func group(file: String, section: String) -> URL? {
    for folder in parents {
      guard let data = folder.smallText(file) else { continue }
      let parts = data.components(separatedBy: "[" + section + "]")
      guard parts.count == 2 else { return nil }
      let lines = parts[1].components(separatedBy: .newlines).prefix {
        !$0.trimmingCharacters(in: .whitespaces).hasPrefix("[")
      }
      let body = lines.joined(separator: "\n")
      func list(_ name: String) -> [String]? {
        let pattern = "(?m)^\\s*" + name + "\\s*=\\s*\\[([^\\]]*)\\]"
        guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)),
          let range = Range(match.range(at: 1), in: body)
        else { return nil }
        var result: [String] = []
        for entry in body[range].split(separator: ",") {
          let value = entry.trimmingCharacters(in: .whitespacesAndNewlines)
          if value.isEmpty { continue }
          guard value.count >= 2, value.first == value.last,
            value.first == "\"" || value.first == "'"
          else { return nil }
          result.append(String(value.dropFirst().dropLast()))
        }
        return result
      }
      guard let members = list("members") else { return nil }
      let excluded = list("exclude")
      if excluded == nil && body.contains("exclude") { return nil }
      return belongs(to: folder, include: members, exclude: excluded ?? []) ? folder : nil
    }
    return nil
  }
}
