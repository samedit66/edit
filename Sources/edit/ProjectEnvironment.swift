import Foundation
import LanguageServer
import PluginAPI

enum EnvironmentMode: String, CaseIterable {
  case automatic = "Automatic"
  case shell = "Shell"
  case mise, asdf
}

struct ProjectEnvironment: Sendable {
  static let miseFiles = [
    "mise.toml", ".mise.toml", "mise.local.toml", ".mise.local.toml", ".config/mise/config.toml",
  ]
  static let watched =
    miseFiles + [".tool-versions", ".env", ".python-version", ".node-version", ".nvmrc"]
  let root: URL
  let mode: EnvironmentMode
  let inputs: ToolSnapshot.Inputs
  let permit: ProcessPermit
  let source: EnvironmentMode
  let variables: [String: String]
  let missing: [String: String]

  private struct Version: Decodable {
    let version: String
    let installed: Bool
  }

  static func missingVersions(_ data: Data) throws -> [String: String] {
    let tools = try JSONDecoder().decode([String: [Version]].self, from: data)
    return tools.compactMapValues { versions in
      guard !versions.contains(where: { $0.installed || $0.version == "system" }) else {
        return nil
      }
      return versions.first?.version
    }
  }

  func warning(for context: ToolContext) -> String? {
    let aliases = ["erlang": "erl", "nodejs": "node", "rust": "rustc"]
    let lines = missing.keys.sorted().compactMap { tool -> String? in
      let name = aliases[tool] ?? tool
      guard let version = missing[tool], let path = context.paths[name],
        context.source(name) == .system, !context.unavailable.contains(name),
        !context.files.contains(name)
      else { return nil }
      return "mise · \(tool)@\(version) is missing. Using \(path)"
    }
    return lines.isEmpty ? nil : lines.joined(separator: "\n")
  }

  private static func automatic(folders: [URL], context: ToolContext, mise: URL?, shims: String)
    throws -> EnvironmentMode
  {
    for folder in folders {
      func exists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: folder.path + "/" + name)
      }
      if miseFiles.contains(where: exists) { return .mise }
      guard exists(".tool-versions") else { continue }
      let path = context.environment["PATH"] ?? ""
      let dirs = path.components(separatedBy: ":")
      let asdf = dirs.contains(shims) || !Executable.candidates("asdf", path: path).isEmpty
      guard mise != nil else {
        if asdf { return .asdf }
        throw EnvironmentFailure("No version manager for .tool-versions")
      }
      guard asdf else { return .mise }
      let miseShims = context.home("MISE_DATA_DIR", ".local/share/mise") + "/shims"
      if let first = dirs.first(where: { $0 == shims || $0 == miseShims }) {
        return first == shims ? .asdf : .mise
      }
      if context.environment["MISE_SHELL"] != nil { return .mise }
      throw EnvironmentFailure("Choose mise or asdf in Project Tools")
    }
    return .shell
  }

  static func resolve(_ context: ToolContext, permit: ProcessPermit, cached: Self?) async throws
    -> Self
  {
    let mode = context.settings["environment"].flatMap(EnvironmentMode.init) ?? .automatic
    let folders = context.folders.filter {
      context.root.pathComponents.starts(with: $0.pathComponents)
    }
    var env = context.environment
    env["PWD"] = context.root.path
    let path = env["PATH"] ?? ""
    let mise = Executable.candidates("mise", path: path).first
    let shims = context.home("ASDF_DATA_DIR", ".asdf") + "/shims"
    let source =
      try mode == .automatic
      ? automatic(folders: folders, context: context, mise: mise, shims: shims)
      : mode
    var paths = folders.flatMap { folder in watched.map { folder.path + "/" + $0 } }
    switch source {
    case .mise:
      // Installing another version need not create a new shim.
      let data = context.home("MISE_DATA_DIR", ".local/share/mise")
      paths += [data + "/shims", data + "/installs/.mise-installs.toml"]
    case .asdf:
      paths.append(shims)
    default: break
    }
    let inputs = ToolSnapshot.Inputs(paths)
    if let cached, cached.root == context.root, cached.mode == mode, cached.source == source,
      cached.inputs == inputs,
      cached.permit === permit
    {
      return cached
    }
    var missing: [String: String] = [:]
    switch source {
    case .mise:
      guard let mise else { throw EnvironmentFailure("mise not found") }
      let base = env
      env = try await EnvironmentProcess.read(
        mise, ["exec", "--", "/usr/bin/env", "-0"],
        root: context.root, environment: env, permit: permit)
      // A successful exec can still select a system binary. This check is advisory.
      if let data = try? await EnvironmentProcess.output(
        mise, ["ls", "--current", "--no-global", "--offline", "--json"],
        root: context.root, environment: base, permit: permit)
      {
        missing = (try? missingVersions(data)) ?? [:]
      }
    case .asdf:
      var directory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: shims, isDirectory: &directory),
        directory.boolValue
      else {
        throw EnvironmentFailure("asdf shims not found")
      }
      env = Executable.environment(env, extra: [shims])
    default: break
    }
    return Self(
      root: context.root, mode: mode, inputs: inputs, permit: permit, source: source,
      variables: env,
      missing: missing)
  }
}

struct EnvironmentFailure: Error {
  let message: String
  init(_ message: String) { self.message = message }
}

@MainActor final class ShellEnvironment {
  var task: Task<[String: String], Error>?

  func variables() async throws -> [String: String] {
    let task = self.task ?? EnvironmentProcess.loadShell()
    self.task = task
    do {
      return try await task.value
    } catch {
      if self.task == task { self.task = nil }
      throw error
    }
  }
}

enum EnvironmentProcess {
  @MainActor static let shell = ShellEnvironment()

  static func loadShell() -> Task<[String: String], Error> {
    Task.detached {
      var base = ProcessInfo.processInfo.environment
      base["MISE_AUTO_INSTALL"] = "0"
      base["MISE_EXEC_AUTO_INSTALL"] = "0"
      let shell = URL(fileURLWithPath: base["SHELL"] ?? "/bin/zsh")
      let marker = UUID().uuidString
      return try await read(
        shell, ["-ilc", "printf '\(marker)'; exec /usr/bin/env -0"],
        root: FileManager.default.homeDirectoryForCurrentUser, environment: base,
        permit: ProcessPermit(), marker: marker)
    }
  }

  static func output(
    _ executable: URL, _ arguments: [String], root: URL,
    environment: [String: String], permit: ProcessPermit
  ) async throws -> Data {
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.environment = environment
    process.currentDirectoryURL = root
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    let pipe = Pipe()
    process.standardOutput = pipe
    let name = executable.lastPathComponent
    let failure = EnvironmentFailure("Could not load environment · " + name)
    let fd = pipe.fileHandleForReading.fileDescriptor
    guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw failure }
    try permit.run(process)
    defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    // Drain while running. Shell startup scripts can leave the pipe open in a child.
    var data = Data()
    var bytes = [UInt8](repeating: 0, count: 16384)
    let deadline = ContinuousClock.now + .seconds(5)
    while true {
      try Task.checkCancellation()
      guard ContinuousClock.now < deadline else { throw EnvironmentFailure("Timed out · " + name) }
      let running = process.isRunning
      let count = Darwin.read(fd, &bytes, bytes.count)
      if count > 0 {
        data.append(contentsOf: bytes.prefix(count))
        guard data.count <= 4 * 1024 * 1024 else { throw failure }
      } else if !running {
        break
      } else {
        try await Task.sleep(for: .milliseconds(15))
      }
    }
    guard process.terminationStatus == 0 else {
      throw EnvironmentFailure(
        "\(name) exited \(process.terminationStatus) · Check your environment in Terminal")
    }
    return data
  }

  static func read(
    _ executable: URL, _ arguments: [String], root: URL,
    environment: [String: String], permit: ProcessPermit, marker: String? = nil
  ) async throws -> [String: String] {
    var data = try await output(
      executable, arguments, root: root, environment: environment, permit: permit)
    let failure = EnvironmentFailure("Could not load environment · " + executable.lastPathComponent)
    if let marker {
      guard let range = data.range(of: Data(marker.utf8)) else { throw failure }
      data = data.suffix(from: range.upperBound)
    }
    guard data.last == 0 else { throw failure }
    var result = [String: String]()
    for entry in data.split(separator: 0) {
      guard let item = String(data: Data(entry), encoding: .utf8),
        let split = item.firstIndex(of: "=")
      else { throw failure }
      result[String(item[..<split])] = String(item[item.index(after: split)...])
    }
    guard result["PATH"] != nil else { throw failure }
    return result
  }
}
