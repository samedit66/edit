import Foundation

struct CLI {
  static let help = """
    Usage: edit [options] [+line] [path[:line[:column]]]

      -w, --wait                     Wait for the file or window to close
      -n, --new, --new-window        Open a new window (default)
      -g, --goto                     Open path at line and optional column
          --foreground               Keep the application attached to the terminal
      -h, --help                     Show this help
      -v, --version                  Show the build version
          --                         End option parsing
      -                              Read stdin into a temporary file

    The default path is the current directory. Git sessions always wait.
    """

  struct UsageError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  var output: String?
  var path: String?
  var line: Int?
  var wait = false
  var foreground = false
  var stdin = false

  init(_ arguments: [String]) throws {
    var options = true
    var goTo = false
    for argument in arguments {
      if options {
        switch argument {
        case "--":
          options = false
          continue
        case "-h", "--help":
          output = Self.help
          return
        case "-v", "--version":
          let version: String
          if let release = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String,
            Bundle.main.bundleIdentifier == "local.edit.texteditor"
          {
            version = release
          } else {
            guard let url = Bundle.module.url(forResource: "VERSION", withExtension: nil) else {
              throw UsageError(message: "Missing VERSION resource")
            }
            version = try String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .newlines)
          }
          output = "edit \(version)"
          return
        case "-w", "--wait":
          wait = true
          continue
        case "--foreground":
          foreground = true
          continue
        case "-g", "--goto":
          goTo = true
          continue
        case "-n", "--new", "--new-window": continue
        case "-": stdin = true
        case let value where value.hasPrefix("-"):
          throw UsageError(message: "Unknown option: \(value)")
        case let value where value.wholeMatch(of: #/\+[0-9]+/#) != nil:
          guard line == nil, let number = Int(value.dropFirst()), number > 0 else {
            throw UsageError(message: "Invalid line: \(value)")
          }
          line = number
          continue
        default: break
        }
      }
      guard path == nil, !argument.isEmpty else {
        throw UsageError(message: "Expected a single path")
      }
      path = argument
    }
    if (goTo || line != nil) && (path == nil || stdin) {
      throw UsageError(message: "Expected a file path for navigation")
    }
  }

  func target(input: FileHandle = .standardInput) throws -> Target {
    if stdin {
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "edit-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      let url = directory.appendingPathComponent("stdin.txt")
      try Data().write(to: url, options: .withoutOverwriting)
      let stream = try FileHandle(forWritingTo: url)
      defer { try? stream.close() }
      while let chunk = try input.read(upToCount: 65536), !chunk.isEmpty {
        try stream.write(contentsOf: chunk)
      }
      return try Target(url.path)
    }
    var target = try Target(path ?? ".", allowNew: true)
    if let line {
      guard target.file != nil, target.point == nil else {
        throw UsageError(message: "Expected a file without another position after +line")
      }
      target.point = Position(line: line, column: 1)
    }
    return target
  }

  func shouldWait(for target: Target, registry: ExtensionRegistry) -> Bool {
    wait || target.file.flatMap { registry.resolve($0)?.manifest.session } != nil
  }

  func detach(_ target: Target) throws {
    let process = Process()
    process.executableURL = Bundle.main.executableURL
    if stdin, let file = target.file {
      process.arguments = ["--foreground", "--", file.path]
    } else {
      process.arguments = ["--foreground"] + CommandLine.arguments.dropFirst()
    }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
  }
}
