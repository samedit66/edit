import Foundation

extension LSPClient {
  package func prepareRename(offset: Int, version: Int) async throws -> String? {
    guard support.rename else { throw LSPError("Rename unavailable") }
    guard support.prepareRename else { return nil }
    let data = try await query(
      "textDocument/prepareRename", offset: offset, version: version, timeout: .seconds(5))
    struct Result: Decodable {
      let range: LSPRange?
      let placeholder: String?
      let defaultBehavior: Bool?
    }
    guard let result = try JSONDecoder().decode(Result?.self, from: data) else {
      throw LSPError("Cannot rename this symbol")
    }
    if result.defaultBehavior == true { return nil }
    let range = try result.range ?? JSONDecoder().decode(LSPRange.self, from: data)
    guard let text = document?.text, let span = LineIndex(text).range(range, strict: true),
      let r = Range(span, in: text)
    else {
      throw LSPError("Invalid rename range")
    }
    return result.placeholder ?? String(text[r])
  }

  package func rename(offset: Int, version: Int, name: String) async throws -> WorkspaceEdit {
    guard support.rename else { throw LSPError("Rename unavailable") }
    let data = try await query(
      "textDocument/rename", offset: offset, version: version, timeout: .seconds(12),
      extra: ["newName": name])
    guard let edit = try JSONDecoder().decode(WorkspaceEdit?.self, from: data) else {
      throw LSPError("No changes")
    }
    return edit
  }
}
