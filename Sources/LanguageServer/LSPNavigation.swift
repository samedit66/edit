import Foundation

package struct NavigationSupport: Sendable {
  package var hover = false
  package var definition = false
  package var implementation = false
  package init() {}
}

struct ProviderSupport: Decodable {
  let enabled: Bool
  init(from decoder: Decoder) throws {
    // Options objects (including {}) also advertise support.
    if let flag = try? decoder.singleValueContainer().decode(Bool.self) {
      enabled = flag
    } else {
      _ = try decoder.container(keyedBy: Keys.self)
      enabled = true
    }
  }
  private enum Keys: CodingKey { case workDoneProgress }
}

package enum HoverContent: Decodable, Equatable, Sendable {
  case text(String)
  case markdown(String)
  case code(String)
  private enum Keys: CodingKey { case kind, language, value }
  package init(from decoder: Decoder) throws {
    if let string = try? decoder.singleValueContainer().decode(String.self) {
      self = .markdown(string)
      return
    }
    let fields = try decoder.container(keyedBy: Keys.self)
    let value = try fields.decode(String.self, forKey: .value)
    if fields.contains(.language) {
      self = .code(value)
    } else if try fields.decode(String.self, forKey: .kind) == "markdown" {
      self = .markdown(value)
    } else {
      self = .text(value)
    }
  }
}

struct HoverResponse: Decodable {
  let contents: [HoverContent]
  let range: LSPRange?
  private enum Keys: CodingKey { case contents, range }
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    range = try c.decodeIfPresent(LSPRange.self, forKey: .range)
    if let many = try? c.decode([HoverContent].self, forKey: .contents) {
      contents = many
    } else {
      contents = [try c.decode(HoverContent.self, forKey: .contents)]
    }
  }
}

package struct HoverResult: Sendable {
  package let contents: [HoverContent]
  package let range: NSRange?
}

package struct DefinitionTarget: Decodable, Sendable {
  package let url: URL
  package let selectionRange: LSPRange
  package let range: LSPRange
  private enum Keys: CodingKey { case uri, range, targetUri, targetRange, targetSelectionRange }
  package init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let link = c.contains(.targetUri)
    url = try c.decode(URL.self, forKey: link ? .targetUri : .uri)
    range = try c.decode(LSPRange.self, forKey: link ? .targetRange : .range)
    selectionRange = link ? try c.decode(LSPRange.self, forKey: .targetSelectionRange) : range
  }

  static func decode(_ data: Data) throws -> [Self] {
    let decoder = JSONDecoder()
    if let single = try? decoder.decode(Self.self, from: data) { return [single] }
    let list = try decoder.decode([Self]?.self, from: data) ?? []
    var seen = Set<Key>()
    return list.filter { seen.insert(Key(url: $0.url, range: $0.selectionRange)).inserted }
  }
  private struct Key: Hashable {
    let url: URL
    let range: LSPRange
  }
}
