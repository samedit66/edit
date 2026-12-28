import Foundation
import PluginAPI

public struct HTMLSyntax: SyntaxProvider {
  public let id = "html.syntax"
  public init() {}

  private static let tokens = try! NSRegularExpression(
    pattern: #"""
      (?ix)
      (?<comment> <!--[\s\S]*?(?:-->|\z) )
      | (?<cdata> <!\[CDATA\[[\s\S]*?(?:\]\]>|\z) )
      | <\?[\s\S]*?(?:\?>|\z)
      | (?<doctype> <!doctype\b[^>]*> )
      | </? (?<tag> [\p{L}_:][\w:.-]* ) (?<attributes> (?: [^<>"'] | "[^"]*" | '[^']*' )* ) >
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
        let cdata = match.range(withName: "cdata").location != NSNotFound
        spans.append(SyntaxSpan(match.range, comment ? .comment : cdata ? .string : .marker))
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

public struct XMLSyntax: SyntaxProvider {
  public let id = "xml.syntax"
  public init() {}

  public func spans(in source: String) -> [SyntaxSpan] {
    HTMLSyntax().spans(in: source)
  }
}
