import Foundation
import PluginAPI

public struct MarkdownSyntax: SyntaxProvider {
  public let id = "markdown.syntax"
  public init() {}

  private static let prefix = try! NSRegularExpression(
    pattern: #"^ {0,3}(?:(#{1,6})(?=\s|$)|(?:[-+*]|\d+[.)])(?=\s)|>+)"#)
  private static let inline = try! NSRegularExpression(
    pattern:
      #"(\x60+[^\x60]+\x60+)|(\*\*[^*]+\*\*|__[^_]+__)|(\*[^*]+\*|(?<!\w)_[^_]+_(?!\w))|(!?\[[^\]]*\]\([^)]+\))|((?<!\\)<(?:!--.*?--|/?[a-zA-Z][\w:.-]*(?:\s(?:[^<>"']|"[^"]*"|'[^']*')*)?/?)>)"#
  )
  private static let fence = try! NSRegularExpression(pattern: #"^ {0,3}(\x60{3,}|~{3,})(.*)$"#)

  public func spans(in source: String) -> [SyntaxSpan] {
    let text = source as NSString
    var result: [SyntaxSpan] = []
    var pending: (delimiter: String, language: String, start: Int)?
    var cursor = 0
    var previous: NSRange?
    while cursor < text.length {
      if Task.isCancelled { return [] }
      var end = 0
      var next = 0
      text.getLineStart(
        nil, end: &next, contentsEnd: &end, for: NSRange(location: cursor, length: 0))
      let line = NSRange(location: cursor, length: end - cursor)
      cursor = next
      // Match only the current line to avoid bridging the entire buffer for each expression.
      let value = text.substring(with: line)
      let local = NSRange(location: 0, length: line.length)
      if let match = Self.fence.firstMatch(in: value, range: local) {
        let delimiter = (value as NSString).substring(with: match.range(at: 1))
        let info = (value as NSString).substring(with: match.range(at: 2)).trimmingCharacters(
          in: .whitespaces)
        if let block = pending {
          guard delimiter.hasPrefix(block.delimiter), info.isEmpty else { continue }
          result.append(
            SyntaxSpan(
              NSRange(location: block.start, length: line.location - block.start),
              .embedded(block.language)))
          pending = nil
        } else {
          let language = info.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? ""
          pending = (delimiter, language, next)
        }
        result.append(SyntaxSpan(line, .marker))
        previous = nil
        continue
      }
      guard pending == nil else { continue }
      let content = value.trimmingCharacters(in: .whitespaces)
      if let previous, !content.isEmpty,
        content.allSatisfy({ $0 == "=" }) || content.allSatisfy({ $0 == "-" })
      {
        result.append(SyntaxSpan(previous, .heading))
        result.append(SyntaxSpan(line, .marker))
      }
      previous = content.isEmpty ? nil : line
      if let prefix = Self.prefix.firstMatch(in: value, range: local) {
        if prefix.range(at: 1).location != NSNotFound {
          result.append(SyntaxSpan(line, .heading))
        } else {
          result.append(
            SyntaxSpan(NSRange(location: line.location, length: prefix.range.length), .marker))
        }
      }
      for match in Self.inline.matches(in: value, range: local) {
        let kind: SyntaxSpan.Kind
        if match.range(at: 1).location != NSNotFound {
          kind = .code
        } else if match.range(at: 2).location != NSNotFound {
          kind = .strong
        } else if match.range(at: 3).location != NSNotFound {
          kind = .emphasis
        } else if match.range(at: 5).location != NSNotFound {
          kind = .embedded("html")
        } else {
          kind = .link
        }
        result.append(
          SyntaxSpan(
            NSRange(location: line.location + match.range.location, length: match.range.length),
            kind))
      }
    }
    if let block = pending {
      result.append(
        SyntaxSpan(
          NSRange(location: block.start, length: text.length - block.start),
          .embedded(block.language)))
    }
    return result
  }
}
