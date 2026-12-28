import Foundation

struct LSPError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

struct Framer {
  private var buffer = Data()
  private var length: Int?
  private static let separator = Data("\r\n\r\n".utf8)

  mutating func receive(_ chunk: Data, emit: (Data) throws -> Void) throws {
    buffer.append(chunk)
    while true {
      if length == nil {
        guard let separator = buffer.range(of: Self.separator) else {
          if buffer.count > 8192 { throw LSPError("Oversized LSP header") }
          return
        }
        let header = buffer[..<separator.lowerBound]
        guard header.count <= 8192, let string = String(data: header, encoding: .ascii) else {
          throw LSPError("Invalid LSP header")
        }
        let fields = string.components(separatedBy: "\r\n").filter {
          $0.lowercased().hasPrefix("content-length:")
        }
        guard fields.count == 1,
          let size = Int(fields[0].dropFirst(15).trimmingCharacters(in: .whitespaces)),
          (1...32 * 1024 * 1024).contains(size)
        else { throw LSPError("Invalid LSP Content-Length") }
        length = size
        buffer.removeSubrange(..<separator.upperBound)
      }
      guard let size = length, buffer.count >= size else { return }
      try emit(Data(buffer.prefix(size)))
      buffer.removeFirst(size)
      length = nil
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
          guard !data.isEmpty else { throw LSPError("Server closed its output") }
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
      } catch { events.finish(throwing: error) }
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
