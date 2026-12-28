import Foundation
import PluginAPI

public struct PythonSyntax: SyntaxProvider {
  public let id = "python.syntax"
  public init() {}

  // Consume strings and comments before looking for identifiers inside them.
  private static let tokens = try! NSRegularExpression(
    pattern: ####"""
      (?x)
      (\#[^\r\n]*)
      | ((?i:fr|rf|rb|br|f|b|u|r)? (?:
          ("""|''') (?: \\[\s\S] | (?!\3)[^\\] )* (?:\3|\z)
          | " (?: \\[^\r\n] | [^"\\\r\n] )* "?
          | ' (?: \\[^\r\n] | [^'\\\r\n] )* '?
        ))
      | (\b(?:and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield)\b)
      | (\b(?:0[xX][\da-fA-F_]+|0[bB][01_]+|0[oO][0-7_]+|\d[\d_]*(?:\.[\d_]*)?(?:[eE][+-]?[\d_]+)?[jJ]?)\b)
      | (\b(?:False|None|True)\b)
      | (@?\b[\p{L}_][\p{L}\p{N}_]*(?=\s*\())
      | \b[A-Z][A-Z_0-9]*\b
      """####)
  public func spans(in source: String) -> [SyntaxSpan] {
    var spans: [SyntaxSpan] = []
    Self.tokens.enumerateMatches(
      in: source, range: NSRange(location: 0, length: source.utf16.count)
    ) { match, _, stop in
      if Task.isCancelled {
        stop.pointee = true
        return
      }
      guard let match else { return }
      let kind: SyntaxSpan.Kind
      if match.range(at: 1).location != NSNotFound {
        kind = .comment
      } else if match.range(at: 2).location != NSNotFound {
        kind = .string
      } else if match.range(at: 4).location != NSNotFound {
        kind = .keyword
      } else if match.range(at: 5).location != NSNotFound {
        kind = .number
      } else if match.range(at: 6).location != NSNotFound {
        kind = .literal
      } else if match.range(at: 7).location != NSNotFound {
        kind = .function
      } else {
        kind = .constant
      }
      spans.append(SyntaxSpan(match.range, kind))
    }
    return spans
  }
}
