import LanguageServer
import PluginAPI
import SwiftUI

extension ToolContext {
  func source(_ name: String) -> String {
    guard let path = paths[name] else { return "Not found" }
    if pins[name] != nil { return "Selected" }
    if path.hasPrefix(root.path + "/") { return "Project" }
    if path.contains("/shims/") { return "Version manager shim" }
    return "System"
  }
  var summary: String {
    var lines = ["Project root · " + root.path, "Detected by " + (detected?.marker ?? "Workspace")]
    for name in choices.keys.sorted() {
      lines.append(name + " · " + source(name) + " · " + (paths[name] ?? "—"))
    }
    return (lines + notes).joined(separator: "\n").replacingOccurrences(
      of: NSHomeDirectory() + "/", with: "~/")
  }
  func matches(_ other: Self, server: String) -> Bool {
    root == other.root && environment == other.environment && options == other.options
      && detachedFiles == other.detachedFiles
      && configuration == other.configuration && blocked == other.blocked
      && command(server) == other.command(server) && serverStamp == other.serverStamp
  }
}

struct ToolDetails: View {
  @ObservedObject var model: Workspace
  let tools: ToolContext
  @State private var versions: [String: String] = [:]
  var body: some View {
    if let server = model.languageService.selected {
      let service = model.languageService
      Section("Language Server") {
        LabeledContent(server.name, value: service.status)
        if let advice = service.guidance { Text(advice).foregroundStyle(.secondary) }
        if let message = service.serverMessage, service.ready {
          Text("Server message · " + message).lineLimit(3).textSelection(.enabled)
        }
        HStack {
          if service.state == .unavailable {
            Button("Refresh Tools") { model.updateTools() }
          } else {
            Button("Restart Server", action: service.restart).disabled(service.state == .restarting)
          }
          if let file = LanguageServerRegistry.executable(tools.command(server.executable)) {
            Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
          }
          Spacer()
          Button("Copy Diagnostics") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(service.diagnosticReport, forType: .string)
          }.help("Copy recent server events without paths, arguments or document text.")
        }
        if let issue = service.issue {
          DisclosureGroup("Last Issue · " + issue.date.formatted(date: .omitted, time: .standard)) {
            if service.ready { Text(issue.advice) }
            Text(issue.details).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
          }
        }
        DisclosureGroup("Recent Events") {
          Text(service.events.reversed().joined(separator: "\n"))
            .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
        }
      }
    }
    Section(model.trust.permit == nil ? "Restricted" : "Trusted") {
      Text(tools.summary).textSelection(.enabled).font(.system(.caption, design: .monospaced))
      if let blocked = tools.blocked { Text(blocked).foregroundStyle(.secondary) }
      HStack {
        Button("Copy Report") {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(tools.summary, forType: .string)
        }
        Button("Refresh Tools") { model.updateTools() }
      }
    }
    if let permit = model.toolPermit {
      Section("Installed Versions") {
        ForEach(tools.versionArguments.keys.sorted(), id: \.self) { name in
          if let path = tools.paths[name], let arguments = tools.versionArguments[name] {
            HStack {
              Text(name)
              Spacer()
              if let value = versions[name] { Text(value).lineLimit(2).foregroundStyle(.secondary) }
              Button("Check") {
                versions[name] = "Checking…"
                Task {
                  let result = await ToolProbe.version(
                    path, arguments: arguments, context: tools, permit: permit)
                  if model.toolPermit === permit && model.tools == tools { versions[name] = result }
                }
              }.disabled(versions[name] == "Checking…")
            }
          }
        }
      }
    }
  }
}

enum ToolProbe {
  static func version(
    _ path: String, arguments: [String], context: ToolContext, permit: ProcessPermit
  ) async -> String {
    guard let file = Executable.candidates(path).first, !path.contains("/shims/") else {
      return "Unavailable"
    }
    let process = Process()
    process.executableURL = file
    process.arguments = arguments
    process.currentDirectoryURL = context.root
    process.environment = context.environment
    process.standardInput = FileHandle.nullDevice
    let out = Pipe()
    process.standardOutput = out
    process.standardError = out
    do {
      try permit.run(process)
      defer { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
      let deadline = ContinuousClock.now + .seconds(3)
      while process.isRunning {
        guard ContinuousClock.now < deadline else { return "Timed out" }
        try await Task.sleep(for: .milliseconds(25))
      }
      guard process.terminationStatus == 0 else { return "Exited \(process.terminationStatus)" }
      let handle = out.fileHandleForReading
      _ = fcntl(handle.fileDescriptor, F_SETFL, O_NONBLOCK)
      let data = try handle.read(upToCount: 4096) ?? Data()
      let result = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).last
      return result.map { String($0.prefix(128)) } ?? "Unknown"
    } catch { return "Unavailable" }
  }
}
