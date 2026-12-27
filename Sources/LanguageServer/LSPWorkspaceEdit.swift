import Foundation

package struct WorkspaceEdit: Decodable, Sendable {
  package struct Annotation: Decodable, Sendable {
    package let label: String
    package let description: String?
    package let needsConfirmation: Bool?
  }
  package struct Edit: Decodable, Sendable {
    package let range: LSPRange
    package let newText: String
    package let annotationId: String?
  }
  package struct File: Sendable {
    package let url: URL
    package let version: Int?
    package let edits: [Edit]
  }
  private struct DocumentChanges: Decodable {
    struct Identifier: Decodable {
      let uri: String
      let version: Int?
    }
    let kind: String?
    let textDocument: Identifier?
    let edits: [Edit]?
  }
  private enum Keys: CodingKey { case changes, documentChanges, changeAnnotations }
  package let files: [File]
  package let annotations: [String: Annotation]

  package init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let labels = try c.decodeIfPresent([String: Annotation].self, forKey: .changeAnnotations) ?? [:]
    annotations = labels
    var items = [File]()
    func append(_ uri: String, _ version: Int?, _ edits: [Edit]) throws {
      guard let url = URL(string: uri), url.isFileURL, [nil, "", "localhost"].contains(url.host),
        url.path.hasPrefix("/"), url.query == nil, url.fragment == nil, !url.path.contains("\0")
      else { throw LSPError("Only local file edits are supported") }
      for id in edits.compactMap(\.annotationId) where labels[id] == nil {
        throw LSPError("Missing change annotation")
      }
      if !edits.isEmpty { items.append(File(url: url, version: version, edits: edits)) }
    }
    if c.contains(.documentChanges) {
      guard !c.contains(.changes) else { throw LSPError("Ambiguous workspace edit") }
      for change in try c.decode([DocumentChanges].self, forKey: .documentChanges) {
        guard change.kind == nil, let doc = change.textDocument, let edits = change.edits else {
          throw LSPError("Creating, moving or deleting files is unsupported")
        }
        try append(doc.uri, doc.version, edits)
      }
    } else {
      for (uri, edits) in try c.decodeIfPresent([String: [Edit]].self, forKey: .changes) ?? [:] {
        try append(uri, nil, edits)
      }
    }
    files = items
  }
}
