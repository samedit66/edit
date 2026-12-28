import Foundation
import LanguageServer

enum ServerState: String {
  case disabled = "Disabled"
  case restricted = "Project Trust Required"
  case unavailable = "Unavailable"
  case starting = "Starting…"
  case running = "Running"
  case restarting = "Reconnecting…"
  case stopped = "Needs Attention"
}

struct ServerIssue {
  let kind: LSPError.Kind
  let details: String
  let date = Date()

  init(_ error: Error) {
    let failure = error as? LSPError
    kind = failure?.kind ?? (error is DecodingError ? .incompatible : .operation)
    switch kind {
    case .framing, .invalidJSON, .connection, .timeout: details = error.localizedDescription
    case .incompatible: details = "Unsupported server response"
    case .operation: details = "Request declined or unavailable"
    }
  }

  var canReconnect: Bool {
    [.connection, .framing, .invalidJSON, .timeout].contains(kind)
  }

  var advice: String {
    switch kind {
    case .framing, .invalidJSON:
      return "Edit couldn’t read the server’s response. Restart the server or check for an update."
    case .connection:
      return "The connection closed unexpectedly. Restart the server to restore language features."
    case .timeout:
      return
        "The server took too long to respond. It may still be loading the project. Try again shortly."
    case .incompatible:
      return "The response format isn’t supported. Check the server version and configuration."
    case .operation:
      return "The request couldn’t be completed. Check the selected tools and try again."
    }
  }
}

// Only editor-generated messages belong here. Server messages, command lines,
// paths and environment variables are never part of a copied report.
struct ServerHistory {
  private(set) var events: [String] = []
  mutating func record(_ message: String) {
    if events.count == 30 { events.removeFirst() }
    let time = Date.now.formatted(date: .omitted, time: .standard)
    events.append(time + "   " + message)
  }
}
