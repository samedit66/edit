import Foundation
import Testing

@testable import LanguageServer

@Test func presentationCapabilities() throws {
  let data = Data(
    #"{"capabilities":{"diagnosticProvider":{"identifier":"ty","workspaceDiagnostics":true,"interFileDependencies":true},"semanticTokensProvider":{"legend":{"tokenTypes":["class"],"tokenModifiers":[]},"range":{},"full":{"delta":true}},"inlayHintProvider":{"resolveProvider":true}}}"#
      .utf8)
  let c = try JSONDecoder().decode(InitializeResult.self, from: data).capabilities
  #expect(c.diagnosticProvider?.workspaceDiagnostics == true)
  #expect(c.inlayHintProvider?.resolve == true)
  let tokens = try #require(c.semanticTokensProvider)
  #expect(tokens.full && tokens.range && tokens.delta && tokens.legend.tokenTypes == ["class"])
}
@Test func serverRefresh() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py")
  let client = LSPClient()
  _ = try await client.start(
    executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script.path, "refresh"],
    root: root)
  let log = root.appendingPathComponent("events")
  for _ in 0..<100 {
    if try String(contentsOf: log, encoding: .utf8).contains("-32601") { break }
    try await Task.sleep(for: .milliseconds(20))
  }
  await client.stop()
  let text = try String(contentsOf: log, encoding: .utf8)
  #expect(text.components(separatedBy: "\"result\": null").count == 4)
  #expect(text.contains("-32601"))
}
@Test func viewportLines() {
  let lines = LineIndex("a\r\n🌊\nb\nc")
  let span = lines.lines(around: NSRange(location: 4, length: 1), padding: 1)
  #expect(lines.offset(span.start) == 0 && lines.offset(span.end) == 7)
  #expect(lines.offset(.init(line: 1, character: Int.max)) == nil)
}
@Test func tokenPositions() throws {
  let legend = SemanticOptions.Legend(
    tokenTypes: ["class", "variable"], tokenModifiers: ["readonly", "deprecated"])
  let source = "🌊ab\r\n c"
  func decode(_ data: [Int]) throws -> [SemanticToken] {
    try SemanticTokens(data: data, resultId: nil).decode(
      legend: legend, source: source, index: LineIndex(source))
  }
  let values = try decode([0, 2, 1, 1, 3, 0, 1, 1, 0, 0, 1, 1, 1, 0, 0])
  #expect(values.map { $0.range.location } == [2, 3, 7])
  #expect(values[0].readonly && values[0].deprecated)
  for data in [
    [1], [0, 1, 2, 0, 0], [0, 2, 3, 0, 0], [0, 2, 1, 4, 0], [0, 2, 2, 0, 0, 0, 1, 1, 1, 0],
  ] {
    #expect(throws: LSPError.self) { try decode(data) }
  }
}
@Test func tokenDelta() async throws {
  let old = SemanticTokens(data: [0, 0, 1, 1, 0], resultId: "one")
  let next = try old.applying(
    Data(
      #"{"resultId":"two","edits":[{"start":3,"deleteCount":1,"data":[0]},{"start":2,"deleteCount":1,"data":[2]}]}"#
        .utf8))
  #expect(next.data == [0, 0, 2, 0, 0])
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py")
  _ = try await client.start(
    executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script.path, "visual"],
    root: root)
  await client.open(
    url: root.appendingPathComponent("doc.py"), language: "python", text: "test", version: 1)
  let index = LineIndex("test")
  for range in [nil, index.lines(around: .init(location: 0, length: 1), padding: 0), nil] {
    let result = try await client.semanticTokens(version: 1, range: range, index: index)
    #expect(result.first?.type == (range == nil ? "class" : "parameter"))
  }
  await client.stop()
  let events = try String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)
  #expect(events.contains("full/delta"))
}
@Test func resolveHintParts() async throws {
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let client = LSPClient()
  let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("Fixtures/server.py")
  _ = try await client.start(
    executable: URL(fileURLWithPath: "/usr/bin/python3"), arguments: [script.path, "visual"],
    root: root)
  let file = root.appendingPathComponent("doc.py")
  await client.open(url: file, language: "python", text: "alpha = 2", version: 1)
  let range = LineIndex("alpha = 2").lines(around: NSRange(location: 0, length: 9), padding: 0)
  let values = try await client.hints(range: range, version: 1)
  let hint = try #require(values.first)
  let resolved = try await client.resolveHint(hint, version: 1)
  #expect(values.count == 2 && resolved.parts.last?.location?.url == file)
  #expect(resolved.edits.first?.newText == ": int")
  await client.stop()
}
