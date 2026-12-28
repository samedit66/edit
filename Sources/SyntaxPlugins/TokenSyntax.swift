import Foundation
import PluginAPI

/// Ordered alternatives consume whole tokens, so strings and comments shield their contents.
public struct TokenSyntax: SyntaxProvider {
  typealias Rule = (SyntaxSpan.Kind, String)

  public let id: String
  private let tokens: NSRegularExpression
  private let groups: [(String, SyntaxSpan.Kind)]

  init(_ language: String, _ rules: [Rule]) {
    id = language + ".syntax"
    groups = rules.enumerated().map { ("token\($0.offset)", $0.element.0) }
    let pattern = zip(groups, rules).map { group, rule in
      "(?<\(group.0)>\(rule.1))"
    }.joined(separator: "|")
    tokens = try! NSRegularExpression(pattern: pattern, options: .anchorsMatchLines)
  }

  public func spans(in source: String) -> [SyntaxSpan] {
    var spans: [SyntaxSpan] = []
    tokens.enumerateMatches(
      in: source, options: .reportProgress, range: NSRange(location: 0, length: source.utf16.count)
    ) { match, _, stop in
      if Task.isCancelled {
        stop.pointee = true
        return
      }
      guard let match else { return }
      for (name, kind) in groups where match.range(withName: name).location != NSNotFound {
        if kind == .constant, match.range(withName: "binding").location != NSNotFound {
          spans.append(SyntaxSpan(match.range(withName: "declaration"), .keyword))
          spans.append(SyntaxSpan(match.range(withName: "binding"), .constant))
        } else if kind == .key, match.range(withName: "property").location != NSNotFound {
          spans.append(SyntaxSpan(match.range(withName: "property"), .key))
        } else {
          spans.append(SyntaxSpan(match.range, kind))
        }
        break
      }
    }
    return spans
  }

  static let blockComment: Rule = (.comment, #"/\*[\s\S]*?(?:\*/|\z)"#)
  static let lineComment: Rule = (.comment, #"//[^\r\n]*"#)
  static let doubleQuoted: Rule = (.string, #""(?:\\[^\r\n]|[^"\\\r\n])*+"?"#)
  static let singleQuoted: Rule = (.string, #"'(?:\\[^\r\n]|[^'\\\r\n])*+'?"#)
  static let number: Rule = (
    .number,
    #"\b(?:0[xX][\da-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?[\d_]+)?)n?\b"#
  )
  static let call: Rule = (.function, #"\b[\p{L}_][\w$]*(?=\h*\()"#)

  // Split a declaration into the keyword and its name without coloring whitespace.
  static func binding(_ keyword: String) -> Rule {
    (.constant, #"\b(?<declaration>\#(keyword))\s+(?<binding>[\p{L}_$][\w$]*)"#)
  }

  static func keywords(_ words: String, ignoringCase: Bool = false) -> Rule {
    let list = words.split(whereSeparator: \.isWhitespace).joined(separator: "|")
    let flags = ignoringCase ? "(?i)" : ""
    return (.keyword, flags + #"\b(?:"# + list + #")\b"#)
  }
}
