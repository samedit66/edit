import Foundation

package struct CompletionOptions: Decodable, Sendable {
  package let triggerCharacters: [String]?
  package let resolveProvider: Bool?
  package let retriggerCharacters: [String]?
}

package struct CompletionEdit: Decodable, Sendable {
  package let newText: String
  package let range: LSPRange?
  package let insert: LSPRange?
  package let replace: LSPRange?
}

package struct CompletionItem: Decodable, Sendable {
  package struct Details: Decodable, Sendable {
    package let detail: String?
    package let description: String?
  }
  package let label: String
  package let labelDetails: Details?
  package let kind: Int?
  package let detail: String?
  package let documentation: HoverContent?
  package let filterText: String?
  package let sortText: String?
  package let preselect: Bool?
  package let tags: [Int]?
  package let deprecated: Bool?
  package let insertText: String?
  package let insertTextFormat: Int?
  package let textEdit: CompletionEdit?
  package let additionalTextEdits: [CompletionEdit]?
  // Preserve opaque server fields for completionItem/resolve.
  var original: Data?
}

package struct CompletionList: Sendable {
  package let items: [CompletionItem]
  package let isIncomplete: Bool

  package static func decode(_ data: Data, preserveItems: Bool) throws -> Self {
    let decoder = JSONDecoder()
    struct List: Decodable {
      let items: [CompletionItem]
      let isIncomplete: Bool
    }
    if !preserveItems {
      if let list = try? decoder.decode(List.self, from: data) {
        return Self(items: list.items, isIncomplete: list.isIncomplete)
      }
      return Self(
        items: try decoder.decode([CompletionItem]?.self, from: data) ?? [], isIncomplete: false)
    }
    let response = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
    let list = response as? [String: Any]
    let entries = (list?["items"] ?? response) as? [[String: Any]] ?? []
    let items = try entries.map { entry in
      let raw = try JSONSerialization.data(withJSONObject: entry)
      var item = try decoder.decode(CompletionItem.self, from: raw)
      item.original = raw
      return item
    }
    return Self(items: items, isIncomplete: list?["isIncomplete"] as? Bool ?? false)
  }
}

package struct SignatureHelp: Decodable, Sendable {
  package struct Signature: Decodable, Sendable {
    package let label: String
    package let documentation: HoverContent?
    package let parameters: [Parameter]?
    package let activeParameter: Int?
  }
  package struct Parameter: Decodable, Sendable {
    package enum Label: Decodable, Sendable {
      case text(String)
      case offsets(Int, Int)
      package init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let text = try? c.decode(String.self) {
          self = .text(text)
        } else {
          var pair = try decoder.unkeyedContainer()
          self = .offsets(try pair.decode(Int.self), try pair.decode(Int.self))
        }
      }
    }
    package let label: Label
    package let documentation: HoverContent?
  }
  package let signatures: [Signature]
  package let activeSignature: Int?
  package let activeParameter: Int?
}

extension LSPClient {
  package func completion(
    offset: Int, version: Int, trigger: String?, incomplete: Bool, onSent: @Sendable () -> Void
  )
    async throws -> CompletionList
  {
    guard let options = support.completion else { throw CancellationError() }
    var context: [String: Any] = ["triggerKind": incomplete ? 3 : 1]
    if let trigger { context = ["triggerKind": 2, "triggerCharacter": trigger] }
    let data = try await query(
      "textDocument/completion", offset: offset, version: version, timeout: .seconds(3),
      context: context, onSent: onSent)
    return try CompletionList.decode(data, preserveItems: options.resolveProvider == true)
  }

  package func resolve(_ item: CompletionItem, version: Int) async throws -> CompletionItem {
    guard let raw = item.original, support.completion?.resolveProvider == true else { return item }
    guard let doc = document, doc.version == version,
      var fields = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
    else { throw CancellationError() }
    let data = try await request("completionItem/resolve", fields, .seconds(2))
    try Task.checkCancellation()
    guard document?.uri == doc.uri, document?.version == version else { throw CancellationError() }
    guard
      let result = try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
        as? [String: Any]
    else { throw LSPError("Invalid completion") }
    fields.merge(result) { _, new in new }
    return try JSONDecoder().decode(
      CompletionItem.self, from: JSONSerialization.data(withJSONObject: fields))
  }

  package func signature(offset: Int, version: Int) async throws -> SignatureHelp? {
    guard support.signature != nil else { return nil }
    let data = try await query(
      "textDocument/signatureHelp", offset: offset, version: version, timeout: .seconds(3))
    return try JSONDecoder().decode(SignatureHelp?.self, from: data)
  }
}
