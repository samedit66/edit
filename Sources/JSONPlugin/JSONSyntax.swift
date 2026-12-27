import Foundation
import PluginAPI

public struct JSONSyntax: SyntaxProvider {
  public let id = "json.syntax"
  public init() {}

  private static let tokens = try! NSRegularExpression(
    pattern: #"""
      (?x)
      ("(?:\\[^\r\n]|[^"\\\r\n])*"?) (\s*:)?
      | (-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)
      | \b(?:true|false|null)\b
      """#)

  public func spans(in source: String) -> [SyntaxSpan] {
    var spans: [SyntaxSpan] = []
    Self.tokens.enumerateMatches(in: source, range: NSRange(source.startIndex..., in: source)) {
      match, _, stop in
      if Task.isCancelled {
        stop.pointee = true
        return
      }
      guard let match else { return }
      if match.range(at: 1).location != NSNotFound {
        let key = match.range(at: 2).location != NSNotFound
        spans.append(SyntaxSpan(match.range(at: 1), key ? .identifier : .string))
      } else {
        spans.append(
          SyntaxSpan(match.range, match.range(at: 3).location != NSNotFound ? .number : .keyword))
      }
    }
    return spans
  }
}
