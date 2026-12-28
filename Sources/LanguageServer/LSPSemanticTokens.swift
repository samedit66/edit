import Foundation

package struct SemanticToken: Sendable {
  package var range: NSRange
  package let type: String
  package let readonly: Bool
  package let deprecated: Bool
}

package struct SemanticTokens: Decodable, Sendable {
  let data: [Int]
  let resultId: String?
  func applying(_ response: Data) throws -> Self {
    struct Delta: Decodable {
      struct Edit: Decodable {
        let start: Int
        let deleteCount: Int
        let data: [Int]?
      }
      let edits: [Edit]
      let resultId: String?
    }
    if let full = try? JSONDecoder().decode(Self.self, from: response) { return full }
    let delta = try JSONDecoder().decode(Delta.self, from: response)
    var output = [Int]()
    var previous = 0
    for edit in delta.edits.sorted(by: { $0.start < $1.start }) {
      guard edit.start >= previous, edit.start <= data.count, edit.deleteCount >= 0,
        edit.deleteCount <= data.count - edit.start
      else { throw LSPError("Invalid semantic token delta") }
      output += data[previous..<edit.start]
      output += edit.data ?? []
      previous = edit.start + edit.deleteCount
    }
    output += data[previous...]
    return Self(data: output, resultId: delta.resultId)
  }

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
        start < text.length,
        !UTF16.isTrailSurrogate(text.character(at: start))
      else { throw invalid }
      // ty includes the terminator in string tokens on each line of a docstring.
      var finish = start + length
      if index.offset(.init(line: line, character: column + length)) == nil {
        guard legend.tokenTypes[kind] == "string",
          let next = index.offset(.init(line: line + 1, character: 0)), finish <= next
        else { throw invalid }
        while finish > start && [10, 13].contains(text.character(at: finish - 1)) { finish -= 1 }
        if finish == start { continue }
      }
      guard finish == text.length || !UTF16.isTrailSurrogate(text.character(at: finish))
      else { throw invalid }
      end = finish
      tokens.append(
        SemanticToken(
          range: NSRange(location: start, length: finish - start), type: legend.tokenTypes[kind],
          readonly: flags & readonly != 0, deprecated: flags & deprecated != 0))
    }
    return tokens
  }
}

extension LSPClient {
  static var semanticCapabilities: [String: Any] {
    [
      "requests": ["full": ["delta": true], "range": true],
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
    if range == nil, options.delta, let old = fullTokens, let id = old.resultId {
      do {
        let changes = try await query(
          "textDocument/semanticTokens/full/delta", version: version, timeout: .seconds(6),
          extra: ["previousResultId": id])
        let updated = try old.applying(changes)
        let tokens = try updated.decode(legend: options.legend, source: doc.text, index: index)
        fullTokens = updated
        return tokens
      } catch is CancellationError { throw CancellationError() } catch {
        try Task.checkCancellation()
        fullTokens = nil
      }
    }
    let method = range == nil ? "full" : "range"
    let data = try await query(
      "textDocument/semanticTokens/" + method, version: version, timeout: .seconds(8), extra: extra)
    let stream = try JSONDecoder().decode(SemanticTokens?.self, from: data)
    let tokens = try stream?.decode(legend: options.legend, source: doc.text, index: index) ?? []
    if range == nil && options.delta { fullTokens = stream }
    return tokens
  }
}
