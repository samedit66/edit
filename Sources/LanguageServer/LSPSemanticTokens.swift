import Foundation

package struct SemanticToken: Sendable {
  package let range: NSRange
  package let type: String
  package let readonly: Bool
  package let deprecated: Bool
}

package struct SemanticTokens: Decodable, Sendable {
  let data: [Int]
  let resultId: String?

  func decode(legend: SemanticOptions.Legend, source: String, index: LineIndex) throws
    -> [SemanticToken]
  {
    let invalid = LSPError("Invalid semantic tokens")
    guard data.count % 5 == 0 else { throw invalid }
    var line = 0
    var column = 0
    var end = 0
    var tokens = [SemanticToken]()
    let text = source as NSString
    func mask(_ name: String) -> Int {
      guard let bit = legend.tokenModifiers.firstIndex(of: name), bit < 31 else { return 0 }
      return 1 << bit
    }
    let readonly = mask("readonly")
    let deprecated = mask("deprecated")
    for i in stride(from: 0, to: data.count, by: 5) {
      if i % 1024 == 0 { try Task.checkCancellation() }
      let dl = data[i]
      let dc = data[i + 1]
      let length = data[i + 2]
      let kind = data[i + 3]
      let flags = data[i + 4]
      guard dl >= 0, dl < index.count, dc >= 0, dc <= text.length, length > 0,
        length <= text.length, flags >= 0, legend.tokenTypes.indices.contains(kind)
      else { throw invalid }
      line += dl
      column = dl == 0 ? column + dc : dc
      guard let start = index.offset(.init(line: line, character: column)), start >= end,
        let finish = index.offset(.init(line: line, character: column + length)),
        !UTF16.isTrailSurrogate(text.character(at: start)),
        finish == text.length || !UTF16.isTrailSurrogate(text.character(at: finish))
      else { throw invalid }
      end = finish
      tokens.append(
        SemanticToken(
          range: NSRange(location: start, length: length), type: legend.tokenTypes[kind],
          readonly: flags & readonly != 0, deprecated: flags & deprecated != 0))
    }
    return tokens
  }
}

extension LSPClient {
  static var semanticCapabilities: [String: Any] {
    [
      "requests": ["full": true, "range": true],
      "tokenTypes":
        "namespace type class enum interface struct typeParameter parameter variable property enumMember event function method macro keyword modifier comment string number regexp operator decorator"
        .split(separator: " ").map(String.init),
      "tokenModifiers": [
        "declaration", "definition", "readonly", "static", "deprecated", "abstract", "async",
        "modification", "documentation", "defaultLibrary",
      ],
      "formats": ["relative"], "overlappingTokenSupport": false, "multilineTokenSupport": false,
      "augmentsSyntaxTokens": true,
    ]
  }
  package func semanticTokens(version: Int, range: LSPRange?, index: LineIndex) async throws
    -> [SemanticToken]
  {
    guard let options = support.semanticTokens, let doc = document else { return [] }
    var extra = [String: Any]()
    if let range {
      extra["range"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(range))
    }
    let method = range == nil ? "full" : "range"
    let data = try await query(
      "textDocument/semanticTokens/" + method, version: version, timeout: .seconds(8), extra: extra)
    guard let stream = try JSONDecoder().decode(SemanticTokens?.self, from: data) else { return [] }
    return try stream.decode(legend: options.legend, source: doc.text, index: index)
  }
}
