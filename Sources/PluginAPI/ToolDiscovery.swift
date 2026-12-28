import Foundation

extension URL {
  package func smallText(_ name: String) -> String? {
    let file = appendingPathComponent(name)
    guard file.isInside(self),
      let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      info.isRegularFile == true, (info.fileSize ?? Int.max) <= 262144,
      let handle = try? FileHandle(forReadingFrom: file)
    else { return nil }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 262145), data.count <= 262144 else { return nil }
    return String(data: data, encoding: .utf8)
  }
}

extension ToolContext {
  package mutating func select(_ name: String, from candidates: [String], pin: String?) {
    var seen = Set<String>()
    let options = candidates.filter { seen.insert($0).inserted }
    choices[name] = options
    paths[name] = pin ?? options.first
    if let pin, Executable.candidates(pin).isEmpty { notes.append("Missing · " + pin) }
  }
  package mutating func discover(_ name: String, pin: String? = nil, aliases: [String] = []) {
    let candidates = ([name] + aliases).flatMap {
      Executable.candidates($0, path: environment["PATH"] ?? "").map(\.path)
    }
    select(name, from: candidates, pin: pin)
  }
  package mutating func prioritize(_ directories: [String]) {
    environment = Executable.environment(environment, extra: directories)
  }
}
extension ToolContext {
  package mutating func runtime(_ name: String) {
    discover(name, pin: pins[name])
    if let path = paths[name], !Executable.candidates(path).isEmpty {
      prioritize([(path as NSString).deletingLastPathComponent])
    } else if pins[name] != nil {
      blocked = "Missing · " + name
    }
  }
  package mutating func fileChoice(_ key: String, candidates: [String], automatic: Bool = true) {
    files.insert(key)
    choices[key] = candidates
    paths[key] = pins[key] ?? (automatic ? candidates.first : nil)
    if let path = paths[key], !FileManager.default.fileExists(atPath: path) {
      blocked = "Missing · " + path
    }
  }
}
