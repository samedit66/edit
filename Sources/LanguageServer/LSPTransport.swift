import Foundation

public struct LSPError: LocalizedError {
  package enum Kind: Sendable {
    case connection, framing, invalidJSON, timeout, operation, incompatible
  }
  package let kind: Kind
  public let errorDescription: String?
  init(_ message: String, kind: Kind = .operation) {
    self.kind = kind
    errorDescription = message
  }
}

struct Framer {
  private var buffer = Data()
  private var length: Int?
  private var frame = 1

  // A malformed header may include source text. Report only protocol structure.
  private func invalid(_ reason: String, bytes: Int) -> LSPError {
    let prefix = buffer.prefix(min(bytes, 8192))
    let offset = prefix.range(of: Data("Content-Length:".utf8)).map {
      prefix.distance(from: prefix.startIndex, to: $0.lowerBound)
    }
    return LSPError(
      "\(reason) (frame \(frame), header \(bytes) bytes, Content-Length offset \(offset.map(String.init) ?? "none"))",
      kind: .framing
    )
  }

  private static let separator = Data("\r\n\r\n".utf8)

  mutating func receive(_ chunk: Data, emit: (Data) throws -> Void) throws {
    buffer.append(chunk)
    while true {
      if length == nil {
        guard let separator = buffer.range(of: Self.separator) else {
          if buffer.count > 8192 { throw invalid("Oversized LSP header", bytes: buffer.count) }
          return
        }
        let header = buffer[..<separator.lowerBound]
        guard header.count <= 8192, let string = String(data: header, encoding: .ascii) else {
          throw invalid("Invalid LSP header", bytes: header.count)
        }
        let fields = string.components(separatedBy: "\r\n").filter {
          $0.lowercased().hasPrefix("content-length:")
        }
        guard fields.count == 1,
          let size = Int(fields[0].dropFirst(15).trimmingCharacters(in: .whitespaces)),
          (1...32 * 1024 * 1024).contains(size)
        else {
          let reason = fields.count == 1 ? "invalid value" : "\(fields.count) fields"
          throw invalid("Invalid LSP Content-Length · \(reason)", bytes: header.count)
        }
        length = size
        buffer.removeSubrange(..<separator.upperBound)
      }
      guard let size = length, buffer.count >= size else { return }
      try emit(Data(buffer.prefix(size)))
      buffer.removeFirst(size)
      length = nil
      frame += 1
    }
  }
}

final class LSPTransport: Sendable {
  let process = Process()
  private let input = Pipe()
  private let writer = DispatchQueue(label: "Edit.LSP.write")
  let messages: AsyncThrowingStream<Data, Error>
  private let events: AsyncThrowingStream<Data, Error>.Continuation

  init(
    executable: URL, arguments: [String], root: URL, environment: [String: String]? = nil,
    permit: ProcessPermit? = nil
  ) throws {
    (messages, events) = AsyncThrowingStream.makeStream()
    let output = Pipe()
    let errors = Pipe()
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = root
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    process.environment = environment
    if let permit { try permit.run(process) } else { try process.run() }
    DispatchQueue.global(qos: .utility).async {
      // Drain stderr independently. Never retain arbitrary server logs.
      while !errors.fileHandleForReading.availableData.isEmpty {}
    }
    DispatchQueue.global(qos: .utility).async { [events] in
      var framer = Framer()
      do {
        while true {
          let data = output.fileHandleForReading.availableData
          guard !data.isEmpty else { throw LSPError("Server closed its output", kind: .connection) }
          try framer.receive(data) { events.yield($0) }
        }
      } catch { events.finish(throwing: error) }
    }
  }

  func write(_ data: Data) {
    writer.async { [input, events] in
      do {
        var packet = Data("Content-Length: \(data.count)\r\n\r\n".utf8)
        packet.append(data)
        try input.fileHandleForWriting.write(contentsOf: packet)
      } catch { events.finish(throwing: LSPError("Server input closed", kind: .connection)) }
    }
  }

  func stop() async {
    events.finish()
    writer.async { [input] in try? input.fileHandleForWriting.close() }
    for i in 0..<40 {
      guard process.isRunning else { return }
      if i == 20 { process.terminate() }
      try? await Task.sleep(for: .milliseconds(20))
    }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    await withCheckedContinuation { continuation in
      DispatchQueue.global().async { [process] in
        process.waitUntilExit()
        continuation.resume()
      }
    }
  }
}
