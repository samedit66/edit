import Foundation

extension ToolContext {
  package var folders: [URL] { detected?.ancestors ?? [root] }
  package func home(_ variable: String, _ fallback: String) -> String {
    if let path = environment[variable], path.hasPrefix("/") { return path }
    return NSHomeDirectory() + "/" + fallback
  }
  package func version(files: [String]) -> String? {
    for folder in folders {
      for name in files {
        if let line = folder.smallText(name)?.split(whereSeparator: \.isNewline).first {
          return String(line).trimmingCharacters(in: .whitespaces)
        }
      }
    }
    return nil
  }
  package func installs(_ dirs: [String], suffix: String = "/bin") -> [String] {
    return dirs.flatMap { base -> [String] in
      let entries = (try? FileManager.default.contentsOfDirectory(atPath: base)) ?? []
      return entries.filter { !$0.hasPrefix(".") }.sorted {
        $0.localizedStandardCompare($1) == .orderedDescending
      }.map { base + "/" + $0 + suffix }
    }
  }
  package mutating func installed(
    _ name: String, bins: [String], request: String? = nil, aliases: [String] = []
  ) -> [String] {
    let names = [name] + aliases
    let found = bins.flatMap { dir in
      names.compactMap { Executable.candidates(dir + "/" + $0).first?.path }
    }
    let system = names.flatMap {
      Executable.candidates($0, path: environment["PATH"] ?? "").map(\.path)
    }
    let all = system + found
    guard var version = request, !version.isEmpty else { return all }
    if version.hasPrefix("v") { version.removeFirst() }
    let preferred = all.filter { path in
      path.split(separator: "/").contains { part in
        let value = String(part.dropFirst(part.first == "v" ? 1 : 0))
        return value == version || value.hasPrefix(version + ".") || value.hasPrefix(version + "-")
          || value.contains("-" + version + ".")
      }
    }
    if preferred.isEmpty {
      notes.append(name + " · verify requested version " + String(version.prefix(40)))
    }
    return preferred + all
  }
  package mutating func use(_ name: String) {
    discover(name, pin: pins[name])
    if pins[name] != nil { prioritizeSelection(name) }
  }
  package mutating func use(_ name: String, candidates: [String]) {
    select(name, from: candidates, pin: pins[name])
    prioritizeSelection(name)
  }
  private mutating func prioritizeSelection(_ name: String) {
    if let path = paths[name], !Executable.candidates(path).isEmpty {
      prioritize([(path as NSString).deletingLastPathComponent])
    } else if pins[name] != nil {
      blocked = "Missing · " + name
    }
  }
}
