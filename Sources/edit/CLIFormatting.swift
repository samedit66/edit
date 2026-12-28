import Foundation
import LanguageServer

extension FormattingRequest {
  func run(
    _ tool: CLIFormatter, timeout: Duration = .seconds(10), permit: ProcessPermit? = nil,
    environment: [String: String] = Executable.environment(), cwd: URL? = nil
  ) async throws -> String {
    try Task.checkCancellation()
    guard let executable = tool.url else {
      throw RefactorError("Missing executable: \(tool.executable)")
    }
    let process = Process()
    process.executableURL = executable
    process.currentDirectoryURL = cwd ?? project
    process.environment = environment
    process.arguments = try arguments(for: tool)
    // Private spool files keep stdin, stdout and stderr independent even for
    // tools that fill their output before reading the entire input.
    let fm = FileManager.default
    let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: folder) }
    func stream(_ name: String, _ contents: Data = Data()) throws -> FileHandle {
      let url = folder.appendingPathComponent(name)
      try contents.write(to: url)
      return try FileHandle(forUpdating: url)
    }
    let input = try stream("in", Data(source.utf8))
    let output = try stream("out")
    let errors = try stream("err")
    defer {
      try? input.close()
      try? output.close()
      try? errors.close()
    }
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    if let permit { try permit.run(process) } else { try process.run() }
    let deadline = ContinuousClock.now + timeout
    let limit = UInt64(max(8_388_608, source.utf8.count * 4))
    defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
    while process.isRunning {
      if ContinuousClock.now >= deadline { throw RefactorError("\(tool.name) timed out") }
      if try output.offset() > limit || errors.offset() > limit {
        throw RefactorError("\(tool.name) output too large")
      }
      try await Task.sleep(for: .milliseconds(15))
    }
    try Task.checkCancellation()
    if process.terminationStatus != 0 {
      try errors.seek(toOffset: 0)
      let message = String(decoding: try errors.read(upToCount: 4096) ?? Data(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines)
      throw RefactorError("\(tool.name) exited \(process.terminationStatus) \(message)")
    }
    guard try output.seekToEnd() <= limit else {
      throw RefactorError("\(tool.name) output too large")
    }
    try output.seek(toOffset: 0)
    guard let text = String(data: try output.readToEnd() ?? Data(), encoding: .utf8),
      !text.utf8.contains(0),
      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw RefactorError("\(tool.name) returned empty or invalid output") }
    return TextEditPlan.normalize(text, crlf: source.contains("\r\n"))
  }
}
