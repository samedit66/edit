import Foundation
import PluginAPI

public struct HTMLSyntax: SyntaxProvider {
  public let id = "html.syntax"
  public init() {}

  private static let tokens = try! NSRegularExpression(
    pattern: #"""
      (?ix)
      (?<comment> <!--[\s\S]*?(?:-->|\z) )
      | (?<doctype> <!doctype\b[^>]*> )
      | </? (?<tag> [a-z][\w:.-]* ) (?<attributes> (?: [^<>"'] | "[^"]*" | '[^']*' )* ) >
      | & (?: [a-z]\w* | \x23\d+ | \x23x[\da-f]+ ) ;
      """#)
  private static let attribute = try! NSRegularExpression(
    pattern: #"([^\s=/>]+)(?:\s*=\s*("[^"]*"|'[^']*'|[^\s>]+))?"#)

  public func spans(in source: String) -> [SyntaxSpan] {
    var spans: [SyntaxSpan] = []
    let text = source as NSString
    Self.tokens.enumerateMatches(in: source, range: NSRange(location: 0, length: text.length)) {
      match, _, stop in
      if Task.isCancelled {
        stop.pointee = true
        return
      }
      guard let match else { return }
      let tag = match.range(withName: "tag")
      if tag.location == NSNotFound {
        let comment = match.range(withName: "comment").location != NSNotFound
        spans.append(SyntaxSpan(match.range, comment ? .comment : .marker))
        return
      }
      spans.append(SyntaxSpan(tag, .keyword))
      let attrs = match.range(withName: "attributes")
      guard attrs.length > 0 else { return }
      let body = text.substring(with: attrs)
      for attr in Self.attribute.matches(
        in: body, range: NSRange(location: 0, length: attrs.length))
      {
        for index in 1...2 {
          var range = attr.range(at: index)
          guard range.location != NSNotFound else { continue }
          range.location += attrs.location
          spans.append(SyntaxSpan(range, index == 1 ? .identifier : .string))
        }
      }
    }
    return spans
  }
}
