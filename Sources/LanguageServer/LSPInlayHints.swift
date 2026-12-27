import Foundation

package struct InlayHint: Sendable {
  package struct Part: Decodable, Sendable {
    package let value: String
    package let tooltip: HoverContent?
    package let location: DefinitionTarget?
  }
  package let position: LSPPosition
  package let parts: [Part]
  package let kind: Int?
  package let paddingLeft: Bool
  package let paddingRight: Bool
  package let tooltip: HoverContent?
  package let edits: [WorkspaceEdit.Edit]
  package let raw: Data

  init?(_ object: [String: Any]) {
    struct Payload: Decodable {
      let position: LSPPosition
      let textEdits: [WorkspaceEdit.Edit]?
      let tooltip: HoverContent?
    }
    guard let data = try? JSONSerialization.data(withJSONObject: object),
      let parsed = try? JSONDecoder().decode(Payload.self, from: data)
    else { return nil }
    raw = data
    position = parsed.position
    edits = parsed.textEdits ?? []
    tooltip = parsed.tooltip
    kind = object["kind"] as? Int
    paddingLeft = object["paddingLeft"] as? Bool ?? false
    paddingRight = object["paddingRight"] as? Bool ?? false
    if let string = object["label"] as? String {
      parts = [Part(value: string, tooltip: nil, location: nil)]
    } else if let values = object["label"] as? [[String: Any]],
      let data = try? JSONSerialization.data(withJSONObject: values),
      let parts = try? JSONDecoder().decode([Part].self, from: data)
    {
      self.parts = parts
    } else {
      return nil
    }
    guard !parts.isEmpty,
      parts.allSatisfy({ !$0.value.isEmpty && !$0.value.contains(where: \.isNewline) })
    else { return nil }
  }
}

extension LSPClient {
  package func hints(range: LSPRange, version: Int) async throws -> [InlayHint] {
    guard support.inlayHints else { return [] }
    let span = try JSONSerialization.jsonObject(with: JSONEncoder().encode(range))
    let data = try await query(
      "textDocument/inlayHint", version: version, timeout: .seconds(6), extra: ["range": span])
    let items =
      try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [[String: Any]]
    return items?.compactMap(InlayHint.init) ?? []
  }

  package func resolveHint(_ hint: InlayHint, version: Int) async throws -> InlayHint {
    guard support.resolveInlayHint else { return hint }
    guard document?.version == version,
      let raw = try JSONSerialization.jsonObject(with: hint.raw) as? [String: Any]
    else { throw CancellationError() }
    let data = try await request("inlayHint/resolve", raw, .seconds(4))
    guard document?.version == version,
      let value = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let resolved = InlayHint(value), resolved.position == hint.position
    else { throw LSPError("Invalid resolved hint") }
    return resolved
  }
}
