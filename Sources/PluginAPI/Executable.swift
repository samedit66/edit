import Foundation

package struct Executable {
  package static func directories(_ path: String, extra: [String] = []) -> [String] {
    let home = NSHomeDirectory()
    var seen = Set<String>()
    let fallback =
      [
        "/.local/bin", "/bin", "/.local/share/mise/shims", "/.asdf/shims", "/.pyenv/shims",
        "/.cargo/bin",
      ].map { home + $0 } + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    return (extra + path.components(separatedBy: ":") + fallback).filter {
      $0.hasPrefix("/") && !$0.contains(":") && seen.insert($0).inserted
    }
  }
  package static func environment(
    _ base: [String: String] = ProcessInfo.processInfo.environment, extra: [String] = []
  ) -> [String: String] {
    var result = base
    result["PATH"] = directories(base["PATH"] ?? "", extra: extra).joined(separator: ":")
    result["MISE_AUTO_INSTALL"] = "0"
    result["MISE_NOT_FOUND_AUTO_INSTALL"] = "0"
    return result
  }
  package static func candidates(
    _ name: String, path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
  ) -> [URL] {
    guard !name.isEmpty, !name.contains("/") || name.hasPrefix("/") else { return [] }
    let paths = name.hasPrefix("/") ? [name] : directories(path).map { $0 + "/" + name }
    return paths.compactMap { file in
      let url = URL(fileURLWithPath: file)
      guard FileManager.default.isExecutableFile(atPath: file),
        (try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey])
          .isRegularFile) == true
      else { return nil }
      return url
    }
  }
}
extension URL {
  package func isInside(_ folder: URL) -> Bool {
    standardizedFileURL.resolvingSymlinksInPath().pathComponents.starts(
      with:
        folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents)
  }
}
