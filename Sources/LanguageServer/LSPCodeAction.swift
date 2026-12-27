import Foundation

package struct CodeAction: Sendable {
  package let title: String
  package let kind: String?
  package let preferred: Bool
  package let disabled: String?
  let raw: Data
  let hasEdit: Bool
  init(_ value: [String: Any], resolve: Bool) throws {
    guard let name = value["title"] as? String else { throw LSPError("Invalid code action") }
    title = name
    kind = value["kind"] as? String
    preferred = value["isPreferred"] as? Bool ?? false
    raw = try JSONSerialization.data(withJSONObject: value)
    hasEdit = value["edit"] is [String: Any]
    if let reason = value["disabled"] as? [String: Any] {
      disabled = reason["reason"] as? String ?? "Unavailable"
    } else if let command = value["command"], !(command is NSNull) {
      disabled = "Server commands are not supported"
    } else {
      disabled = hasEdit || resolve ? nil : "No text edits"
    }
  }
}

extension LSPClient {
  package func codeActions(range: NSRange, diagnostics: [Diagnostic], only: String?, version: Int)
    async throws -> [CodeAction]
  {
    guard support.codeAction, let text = document?.text, Range(range, in: text) != nil else {
      throw LSPError("Code actions unavailable")
    }
    let index = LineIndex(text)
    let span = LSPRange(
      start: index.position(range.location), end: index.position(NSMaxRange(range)))
    let items = try diagnostics.filter { item in
      range.location <= NSMaxRange(item.range) && NSMaxRange(range) >= item.range.location
    }.compactMap { try $0.original.map { try JSONSerialization.jsonObject(with: $0) } }
    var context: [String: Any] = ["diagnostics": items, "triggerKind": 1]
    if let only { context["only"] = [only] }
    let data = try await query(
      "textDocument/codeAction", version: version, timeout: .seconds(8), context: context,
      extra: ["range": try JSONSerialization.jsonObject(with: JSONEncoder().encode(span))])
    let values =
      try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [[String: Any]]
      ?? []
    return try values.map { try CodeAction($0, resolve: support.codeActionResolve) }.sorted {
      $0.preferred && !$1.preferred
    }
  }

  package func actionEdit(_ action: CodeAction, version: Int) async throws -> WorkspaceEdit {
    guard document?.version == version else { throw CancellationError() }
    if let reason = action.disabled { throw LSPError(reason) }
    var data = action.raw
    if !action.hasEdit {
      guard support.codeActionResolve,
        let params = try JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { throw LSPError("No edit available") }
      data = try await request("codeAction/resolve", params, .seconds(8))
    }
    guard let value = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw LSPError("Invalid code action")
    }
    if let reason = try CodeAction(value, resolve: false).disabled { throw LSPError(reason) }
    struct Result: Decodable { let edit: WorkspaceEdit }
    return try JSONDecoder().decode(Result.self, from: data).edit
  }
}
