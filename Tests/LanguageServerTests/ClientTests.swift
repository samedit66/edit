import Foundation
import Testing

@testable import LanguageServer

@Test func frames() throws {
  let payload = Data("кириллица 🌊".utf8)
  var frame = Data(
    "Content-Length: \(payload.count)\r\nContent-Type: application/json\r\n\r\n".utf8)
  frame.append(payload)
  var parser = Framer()
  var packets: [Data] = []
  for byte in frame { try parser.receive(Data([byte])) { packets.append($0) } }
  try parser.receive(frame + frame) { packets.append($0) }
  #expect(packets == [payload, payload, payload])
  for header in ["oops", "Content-Length: 0", "Content-Length: 999999999"] {
    #expect(throws: LSPError.self) { try parser.receive(Data((header + "\r\n\r\n").utf8)) { _ in } }
  }
}

@Test func malformedHeaderDiagnostics() throws {
  for (header, detail) in [
    ("secretContent-Length: 2", "offset 6"),
    ("Content-Length: secret", "invalid value"),
    ("Content-Length: 1\r\nContent-Length: 2", "2 fields"),
    ("secret", "offset none"),
  ] {
    var parser = Framer()
    let bytes = Data("Content-Length: 2\r\n\r\n{}\(header)\r\n\r\nsecret".utf8)
    do {
      try parser.receive(bytes) { _ in }
      Issue.record("Accepted malformed header")
    } catch let error as LSPError {
      #expect(error.localizedDescription.contains("frame 2"))
      #expect(error.localizedDescription.contains(detail))
      #expect(!error.localizedDescription.contains("secret"))
    }
  }
}

@Test func positions() throws {
  let index = LineIndex("й🌊\r\n\re\u{301}\n")
  #expect(index.position(3) == LSPPosition(line: 0, character: 3))
  #expect(index.position(5) == LSPPosition(line: 1, character: 0))
  #expect(index.position(9) == LSPPosition(line: 3, character: 0))
  #expect(
    index.range(LSPRange(start: index.position(3), end: index.position(9)))
      == NSRange(location: 3, length: 6))
  #expect(index.range(LSPRange(start: index.position(4), end: index.position(9))) == nil)
  for old in ["", "🌊\r\nhello", "é", "a\rb", "xy"] {
    for new in ["🌊\nhello", "e\u{301}", "a\r\nb", "", "xyz"] {
      let delta = ContentChange.incremental(from: old, to: new)
      let sourceRange = try #require(delta.range)
      let range = try #require(LineIndex(old).range(sourceRange))
      let result = (old as NSString).replacingCharacters(in: range, with: delta.text)
      #expect(result.utf8.elementsEqual(new.utf8))
    }
  }
}

private let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py").path

@Test(arguments: ["hang", "crash", "bad", "incremental"])
func lifecycle(_ mode: String) async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  do {
    _ = try await client.start(
      executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script, mode], root: root,
      timeout: mode == "hang" ? .milliseconds(300) : .seconds(5))
    #expect(mode == "incremental")
    await client.open(
      url: root.appendingPathComponent("a.py"), language: "python", text: "hi", version: 1)
    await client.change(text: "hi!", version: 2)
    await client.save()
    await client.stop()
    let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
    #expect(log.contains("\"character\": 2"))
    #expect(log.contains("\"text\": \"hi!\""))
    #expect(
      log.split(separator: "\n").map { $0.split(separator: " ")[2] } == [
        "initialize", "initialized", "textDocument/didOpen", "textDocument/didChange",
        "textDocument/didSave", "textDocument/didClose", "shutdown", "exit",
      ])
  } catch {
    if mode == "incremental" { throw error }
    let failure = try #require(error as? LSPError)
    let expected: LSPError.Kind = mode == "bad" ? .framing : mode == "hang" ? .timeout : .connection
    #expect(failure.kind == expected)
    if mode == "hang" { #expect(error.localizedDescription.contains("timed out")) }
  }
  await client.stop()
}

@Test func syncCapabilities() throws {
  let simple = try JSONDecoder().decode(Sync.self, from: Data("2".utf8))
  #expect(simple.change == 2 && simple.openClose)
  let full = try JSONDecoder().decode(Sync.self, from: Data(#"{"change":1,"save":true}"#.utf8))
  #expect(full.change == 1 && full.save && !full.includeText)
  let none = try JSONDecoder().decode(Sync.self, from: Data("0".utf8))
  #expect(!none.openClose)
}

@Test func reverseReplies() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  _ = try await client.start(
    executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script, "reverse"], root: root
  )
  async let a = client.request("echo", ["n": 1], .seconds(2))
  async let b = client.request("echo", ["n": 2], .seconds(2))
  let replies = try await [a, b]
  await client.stop()
  #expect(
    try replies.map { try JSONDecoder().decode([String: Int].self, from: $0)["n"] } == [1, 2])
}

@Test func stopDuringStartup() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  let launch = Task {
    try await client.start(
      executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script, "hang"], root: root)
  }
  for _ in 0..<100 {
    if FileManager.default.fileExists(atPath: root.appendingPathComponent("events").path) { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  await client.stop()
  if case .success = await launch.result { Issue.record("Startup succeeded after stop") }
}

@Test(arguments: ["\n", "\r\n"])
func diagnosticIncludingLineEnding(_ newline: String) {
  let index = LineIndex("print(x)" + newline + "next")
  let start = LSPPosition(line: 0, character: 6)
  let end = LSPPosition(line: 0, character: 8 + newline.utf16.count)
  #expect(index.range(LSPRange(start: start, end: end)) == NSRange(location: 6, length: 2))
  #expect(index.range(LSPRange(start: end, end: end)) == nil)
  #expect(index.range(LSPRange(start: start, end: LSPPosition(line: 2, character: 1))) == nil)
}

@Test func navigationResponses() throws {
  let decoder = JSONDecoder()
  let hover = try decoder.decode(
    HoverResponse.self,
    from: Data(#"{"contents":["**name**",{"language":"python","value":"x: int"}]}"#.utf8))
  #expect(hover.contents == [.markdown("**name**"), .code("x: int")])
  #expect(hover.range == nil)
  for kind in ["plaintext", "markdown"] {
    let source = #"{"contents":{"kind":"\#(kind)","value":"example"}}"#
    let item = try decoder.decode(HoverResponse.self, from: Data(source.utf8))
    #expect(item.contents == [kind == "markdown" ? .markdown("example") : .text("example")])
  }
  let empty = Data("null".utf8)
  #expect(try decoder.decode(HoverResponse?.self, from: empty) == nil)
  #expect(try DefinitionTarget.decode(empty).isEmpty)
  let span = #"{"start":{"line":0,"character":0},"end":{"line":0,"character":4}}"#
  let selection = span.replacingOccurrences(of: "character\":0", with: "character\":1")
  let link =
    #"{"targetUri":"file:///a%20b.py","targetRange":\#(span),"targetSelectionRange":\#(selection)}"#
  let location = #"{"uri":"file:///b.py","range":\#(span)}"#
  let targets = try DefinitionTarget.decode(Data("[\(link),\(link),\(location)]".utf8))
  #expect(targets.count == 2)
  #expect(targets.first?.url.path == "/a b.py")
  #expect(targets.first?.selectionRange.start.character == 1)
  #expect(try DefinitionTarget.decode(Data(location.utf8)).count == 1)
}

@Test func cancelledHoverAndLateReply() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  _ = try await client.start(
    executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script, "delay"], root: root)
  await client.open(
    url: root.appendingPathComponent("file.py"), language: "python", text: "🌊a\r\nb", version: 7)
  let log = root.appendingPathComponent("events")
  func events() throws -> String { try String(contentsOf: log, encoding: .utf8) }
  let pending = Task { try await client.hover(offset: 2, version: 7) }
  for _ in 0..<100 {
    if try events().contains("textDocument/hover") { break }
    try await Task.sleep(for: .milliseconds(10))
  }
  pending.cancel()
  do {
    _ = try await pending.value
    Issue.record("Expected cancellation")
  } catch is CancellationError {}
  let definition = Task { try await client.definition(offset: 5, version: 7) }
  for _ in 0..<100 {
    if try events().contains("textDocument/definition") { break }
    try await Task.sleep(for: .milliseconds(10))
  }
  await client.change(text: "different", version: 8)
  do {
    _ = try await definition.value
    Issue.record("Expected stale result to be discarded")
  } catch is CancellationError {}
  let outstanding = Task { try await client.hover(offset: 2, version: 8) }
  for _ in 0..<100 {
    if try events().components(separatedBy: "textDocument/hover").count == 3 { break }
    try await Task.sleep(for: .milliseconds(10))
  }
  await client.stop()
  if case .success = await outstanding.result { Issue.record("Expected shutdown") }
  let logText = try events()
  #expect(logText.contains("$/cancelRequest"))
  #expect(logText.contains("\"character\": 2"))
  #expect(logText.contains("\"line\": 1"))
  #expect(logText.contains("shutdown"))
  #expect(logText.contains(" exit "))
}
@Test func workspaceConfiguration() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  _ = try await client.start(
    executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script, "settings"],
    root: root, options: Data(#"{"sample":true}"#.utf8), configuration: ["file": "test.ecf"])
  await client.stop()
  let log = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
  #expect(log.contains(#""sample": true"#))
  #expect(log.contains(#"["test.ecf", null, null]"#))
}
@Test(arguments: [true, false]) func booleanCompletion(_ enabled: Bool) throws {
  let packet = Data("{\"capabilities\":{\"completionProvider\":\(enabled)}}".utf8)
  let result = try JSONDecoder().decode(InitializeResult.self, from: packet)
  #expect((result.capabilities.completion != nil) == enabled)
}
