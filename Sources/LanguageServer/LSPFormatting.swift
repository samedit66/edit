import Foundation

package struct FormattingOptions: Codable, Equatable, Sendable {
  package let tabSize: Int
  package let insertSpaces: Bool
  package init(tabSize: Int, insertSpaces: Bool) {
    self.tabSize = tabSize
    self.insertSpaces = insertSpaces
  }
}

extension LSPClient {
  package func format(range: NSRange?, options: FormattingOptions, version: Int) async throws
    -> [WorkspaceEdit.Edit]?
  {
    guard let doc = document, doc.version == version else { throw CancellationError() }
    var extra: [String: Any] = [
      "options": ["tabSize": options.tabSize, "insertSpaces": options.insertSpaces]
    ]
    if let range {
      guard support.rangeFormatting, range.length > 0, Range(range, in: doc.text) != nil else {
        throw LSPError("Invalid formatting range")
      }
      let lines = LineIndex(doc.text)
      let span = LSPRange(
        start: lines.position(range.location), end: lines.position(NSMaxRange(range)))
      extra["range"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(span))
    } else if !support.formatting {
      throw LSPError("Document formatting unavailable")
    }
    let data = try await query(
      range == nil ? "textDocument/formatting" : "textDocument/rangeFormatting", version: version,
      timeout: .seconds(10), extra: extra)
    return try JSONDecoder().decode([WorkspaceEdit.Edit]?.self, from: data)
  }
}
