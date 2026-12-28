import Foundation

package struct Problem: Sendable {
  package struct Related: Decodable, Sendable {
    package let location: DefinitionTarget
    package let message: String
  }
  package var id = UUID()
  package fileprivate(set) var range: LSPRange
  package let severity: Int
  package let message: String
  package let source: String?
  package let code: String?
  package let tags: [Int]
  package let related: [Related]
  fileprivate var raw: Data?
  package var provisional: Bool { raw == nil }
  package func stale() -> Self {
    var copy = self
    copy.raw = nil
    return copy
  }

  init?(_ value: [String: Any]) {
    struct Payload: Decodable {
      let range: LSPRange
      let message: String
      let relatedInformation: [Related]?
    }
    guard let data = try? JSONSerialization.data(withJSONObject: value),
      let payload = try? JSONDecoder().decode(Payload.self, from: data),
      payload.range.start.line >= 0, payload.range.start.character >= 0,
      payload.range.end.line >= 0, payload.range.end.character >= 0,
      payload.range.start.line < Int.max, payload.range.start.character < Int.max
    else { return nil }
    raw = data
    range = payload.range
    message = payload.message
    let level = value["severity"] as? Int ?? 1
    severity = (1...4).contains(level) ? level : 1
    source = value["source"] as? String
    code = value["code"] as? String ?? (value["code"] as? Int).map(String.init)
    tags = value["tags"] as? [Int] ?? []
    related = payload.relatedInformation ?? []
  }

  package func render(_ index: LineIndex) -> Diagnostic? {
    guard let span = index.range(range) else { return nil }
    let details = [source, code].compactMap { $0 }.joined(separator: " · ")
    let links = related.map { "\($0.location.url.lastPathComponent) · \($0.message)" }
    return Diagnostic(
      range: span, severity: severity,
      message: ([message, details] + links).filter { !$0.isEmpty }.joined(separator: "\n"),
      problem: self)
  }
}

public struct Diagnostic: Sendable {
  public let range: NSRange
  public let severity: Int
  public let message: String
  package let problem: Problem
  package var tags: [Int] { problem.tags }
  var original: Data? { problem.raw }

  // Positions may move locally, but server-owned code action data cannot be rebased.
  package func provisional(at span: NSRange, range: LSPRange) -> Self {
    var copy = problem
    copy.range = range
    copy.raw = nil
    return Self(range: span, severity: severity, message: message, problem: copy)
  }
}

public struct DiagnosticReport: Sendable {
  package let url: URL
  package let version: Int?
  package let resultID: String?
  package let items: [Problem]?
  init?(_ data: [String: Any], uri: String? = nil) {
    guard let name = uri ?? data["uri"] as? String, let file = URL(string: name), file.isFileURL,
      ["", "localhost"].contains(file.host ?? "")
    else { return nil }
    url = file.standardizedFileURL
    version = data["version"] as? Int
    resultID = data["resultId"] as? String
    if data["kind"] as? String == "unchanged" {
      items = nil
    } else if let list = (data["diagnostics"] ?? data["items"]) as? [[String: Any]] {
      items = list.compactMap(Problem.init)
    } else {
      return nil
    }
  }
}
extension LSPClient {
  package func documentDiagnostics(version: Int, previous: String?) async throws
    -> [DiagnosticReport]
  {
    guard let doc = document, let provider = support.diagnostic else { return [] }
    var params = [String: Any]()
    params["identifier"] = provider.identifier
    params["previousResultId"] = previous
    let data = try await query(
      "textDocument/diagnostic", version: version, timeout: .seconds(8), extra: params)
    guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let result = DiagnosticReport(value, uri: doc.uri)
    else { throw LSPError("Invalid diagnostics") }
    let related = value["relatedDocuments"] as? [String: [String: Any]] ?? [:]
    return [result] + related.compactMap { DiagnosticReport($0.value, uri: $0.key) }
  }
}
extension LSPClient {
  static func reports(_ value: [String: Any]) -> [DiagnosticReport] {
    (value["items"] as? [[String: Any]] ?? []).compactMap { DiagnosticReport($0) }
  }

  package func workspaceDiagnostics(
    previous: [URL: String], progress: @escaping @Sendable ([DiagnosticReport]) -> Void
  ) async throws -> [DiagnosticReport] {
    guard support.diagnostic?.workspaceDiagnostics == true else { return [] }
    let token = UUID().uuidString
    var params: [String: Any] = [
      "previousResultIds": previous.map { ["uri": $0.key.absoluteString, "value": $0.value] },
      "partialResultToken": token,
    ]
    params["identifier"] = support.diagnostic?.identifier
    diagnosticProgress[token] = progress
    defer { diagnosticProgress[token] = nil }
    let data = try await request("workspace/diagnostic", params, .seconds(60))
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw LSPError("Invalid workspace diagnostics")
    }
    return Self.reports(object)
  }
}
