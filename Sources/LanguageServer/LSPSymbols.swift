import Foundation

package struct DocumentHighlight: Decodable, Sendable {
  package let range: LSPRange
  package let kind: Int?
}

// Both flat SymbolInformation and recursive DocumentSymbol have a common
// presentation. Keep the enclosing range for determining the current symbol.
package struct LSPSymbol: Sendable {
  package let name: String
  package let kind: Int
  package let detail: String?
  package let container: String?
  package let depth: Int
  package let deprecated: Bool
  package let url: URL
  package let target: DefinitionTarget?
  let original: Data?

  private struct Location: Decodable {
    let uri: URL
    let range: LSPRange?
  }
  private struct Item: Decodable {
    let name: String
    let kind: Int
    let detail: String?
    let containerName: String?
    let tags: [Int]?
    let deprecated: Bool?
    let range: LSPRange?
    let selectionRange: LSPRange?
    let location: Location?
    let children: [Item]?
  }

  static func decode(_ data: Data, document: URL? = nil, resolve: Bool = false) throws -> [Self] {
    let items = try JSONDecoder().decode([Item]?.self, from: data) ?? []
    let raw =
      resolve
      ? try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? [[String: Any]]
      : nil
    struct LocationKey: Hashable {
      let url: URL
      let position: LSPPosition
      let name: String
      let kind: Int
    }
    var seen = Set<LocationKey>()
    var rows: [Self] = []
    func append(_ item: Item, depth: Int, parent: String?, original: Data? = nil) {
      guard let url = item.location?.uri ?? document, url.isFileURL,
        url.host == nil || url.host == "" || url.host == "localhost"
      else { return }
      let range = item.location?.range ?? item.range
      let target = range.map {
        DefinitionTarget(url: url, range: $0, selection: item.selectionRange)
      }
      if document == nil, let target {
        let key = LocationKey(
          url: url.standardizedFileURL, position: target.selectionRange.start,
          name: item.name, kind: item.kind)
        guard seen.insert(key).inserted else { return }
      }
      if target != nil || original != nil {
        rows.append(
          Self(
            name: item.name, kind: item.kind, detail: item.detail,
            container: parent ?? item.containerName,
            depth: depth, deprecated: item.deprecated == true || item.tags?.contains(1) == true,
            url: url, target: target, original: original))
      }
      for child in item.children ?? [] { append(child, depth: depth + 1, parent: item.name) }
    }
    for (i, item) in items.enumerated() {
      try Task.checkCancellation()
      let original =
        item.location?.range == nil
        ? try raw.map { try JSONSerialization.data(withJSONObject: $0[i]) } : nil
      append(item, depth: 0, parent: nil, original: original)
    }
    return rows
  }

  func resolved(_ data: Data) throws -> DefinitionTarget {
    let item = try JSONDecoder().decode(Item.self, from: data)
    guard let location = item.location, location.uri == url, let range = location.range else {
      throw LSPError("Missing symbol range")
    }
    return DefinitionTarget(url: url, range: range)
  }
}

extension LSPClient {
  package func typeDefinition(offset: Int, version: Int) async throws -> [DefinitionTarget] {
    guard support.typeDefinition else { return [] }
    return try DefinitionTarget.decode(
      await query(
        "textDocument/typeDefinition", offset: offset, version: version, timeout: .seconds(5)))
  }

  package func references(url: URL, position: LSPPosition, includeDeclaration: Bool) async throws
    -> [DefinitionTarget]
  {
    guard support.references else { return [] }
    let data = try await request(
      "textDocument/references",
      [
        "textDocument": ["uri": url.absoluteString],
        "position": ["line": position.line, "character": position.character],
        "context": ["includeDeclaration": includeDeclaration],
      ], .seconds(10))
    return try DefinitionTarget.decode(data)
  }

  package func highlights(offset: Int, version: Int) async throws -> [DocumentHighlight] {
    guard support.documentHighlight else { return [] }
    let data = try await query(
      "textDocument/documentHighlight", offset: offset, version: version, timeout: .seconds(2))
    return try JSONDecoder().decode([DocumentHighlight]?.self, from: data) ?? []
  }

  package func documentSymbols(version: Int) async throws -> [LSPSymbol] {
    guard support.documentSymbol, let uri = document?.uri, let url = URL(string: uri) else {
      return []
    }
    let data = try await query(
      "textDocument/documentSymbol", version: version, timeout: .seconds(3))
    return try LSPSymbol.decode(data, document: url)
  }

  package func workspaceSymbols(_ term: String) async throws -> [LSPSymbol] {
    guard support.workspaceSymbol else { return [] }
    let data = try await request("workspace/symbol", ["query": term], .seconds(5))
    return try LSPSymbol.decode(data, resolve: support.workspaceSymbolResolve)
  }

  package func resolveSymbol(_ symbol: LSPSymbol) async throws -> DefinitionTarget {
    if let target = symbol.target { return target }
    guard support.workspaceSymbolResolve, let data = symbol.original,
      let params = try JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { throw LSPError("Cannot resolve symbol") }
    return try symbol.resolved(await request("workspaceSymbol/resolve", params, .seconds(3)))
  }
}
