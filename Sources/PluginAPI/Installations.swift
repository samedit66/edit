import Foundation

extension ToolContext {
  package var folders: [URL] { detected?.ancestors ?? [root] }
  package func home(_ variable: String, _ fallback: String) -> String {
    if let path = environment[variable], path.hasPrefix("/") { return path }
    return NSHomeDirectory() + "/" + fallback
  }
  package func version(_ tool: String, files: [String] = []) -> String? {
    for folder in folders {
      for name in files {
        if let line = folder.smallText(name)?.split(whereSeparator: \.isNewline).first {
          return String(line).trimmingCharacters(in: .whitespaces)
        }
      }
      for cfg in ["mise.toml", ".mise.toml", ".tool-versions"] {
        guard let data = folder.smallText(cfg) else { continue }
        var tools = cfg == ".tool-versions"
        for row in data.split(whereSeparator: \.isNewline) {
          let line = row.trimmingCharacters(in: .whitespaces)
          if line.hasPrefix("[") {
            tools = line == "[tools]"
            continue
          }
          let tokens = line.split { $0.isWhitespace || "=\"'".contains($0) }
          if tools, tokens.count >= 2, tokens[0] == tool[...] { return String(tokens[1]) }
        }
      }
    }
    return nil
  }
  package func installs(_ tool: String, other: [String] = [], suffix: String = "/bin") -> [String] {
    let dirs =
      other + [
        home("MISE_DATA_DIR", ".local/share/mise") + "/installs/" + tool,
        home("ASDF_DATA_DIR", ".asdf") + "/installs/" + tool,
      ]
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
    let direct = system.filter {
      !$0.contains("/shims/") && !$0.contains(".app/Contents/Resources/")
    }
    let all = direct + found + system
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
  package mutating func use(_ name: String, candidates: [String]) {
    select(name, from: candidates, pin: pins[name])
    if let path = paths[name], !Executable.candidates(path).isEmpty {
      prioritize([(path as NSString).deletingLastPathComponent])
    } else if pins[name] != nil {
      blocked = "Missing · " + name
    }
  }
}
