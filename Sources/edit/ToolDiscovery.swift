import Foundation

extension URL {
  func smallText(_ name: String) -> String? {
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
  mutating func select(_ name: String, from candidates: [String], pin: String?) {
    var seen = Set<String>()
    let options = candidates.filter { seen.insert($0).inserted }
    choices[name] = options
    paths[name] = pin ?? options.first
    if let pin, Executable.candidates(pin).isEmpty { notes.append("Missing · " + pin) }
  }
  mutating func discover(_ name: String, pin: String? = nil, aliases: [String] = []) {
    let candidates = ([name] + aliases).flatMap {
      Executable.candidates($0, path: environment["PATH"] ?? "").map(\.path)
    }
    select(name, from: candidates, pin: pin)
  }
  mutating func prioritize(_ directories: [String]) {
    environment = Executable.environment(environment, extra: directories)
  }
  static func interpreter(in folder: URL) -> String? {
    guard folder.smallText("pyvenv.cfg") != nil else { return nil }
    for name in ["python", "python3"] {
      let path = folder.appendingPathComponent("bin/" + name).path
      if !Executable.candidates(path).isEmpty { return path }
    }
    return nil
  }
  mutating func python(pin: String?, shared: URL? = nil) {
    let active = environment.removeValue(forKey: "VIRTUAL_ENV")
    if let active {
      environment["PATH"] = environment["PATH"]?.components(separatedBy: ":").filter {
        $0 != active + "/bin"
      }.joined(separator: ":")
    }
    var folders = [root.appendingPathComponent(".venv")]
    if let shared { folders.append(shared.appendingPathComponent(".venv")) }
    folders += ["venv", "env", ".env"].map { root.appendingPathComponent($0) }
    if let active, URL(fileURLWithPath: active).isInside(root) {
      folders.append(URL(fileURLWithPath: active))
    }
    let local = folders.filter { $0.isInside(shared ?? root) }.compactMap(Self.interpreter)
    let system = ["python3", "python"].flatMap {
      Executable.candidates($0, path: environment["PATH"] ?? "").map(\.path)
    }
    select("python", from: local + system, pin: pin)
    guard let path = paths["python"], !Executable.candidates(path).isEmpty else { return }
    let bin = URL(fileURLWithPath: path).deletingLastPathComponent()
    let prefix = bin.deletingLastPathComponent()
    prioritize([bin.path])
    if prefix.smallText("pyvenv.cfg") != nil {
      environment["VIRTUAL_ENV"] = prefix.path
      environment.removeValue(forKey: "PYTHONHOME")
    }
  }
}
