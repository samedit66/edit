import Foundation
import PluginAPI

public struct TOMLSyntax: SyntaxProvider {
  public let id = "toml.syntax"
  public init() {}

  private static let tokens = try! NSRegularExpression(
    pattern: ####"""
      (?xm)
      (?<comment> \#[^\r\n]* )
      | (?<table> ^[\t\x20]*\[{1,2}(?: "[^"\r\n]*" | '[^'\r\n]*' | [^"'\]\r\n] )*\]{1,2} )
      | (?<multi> """(?:\\[\s\S]|[^"\\]|"(?!""))*(?:""")? | '''[\s\S]*?(?:'''|\z) )
      | (?<key> (?!-?[0-9_]+\.[0-9]) (?: [\w-]+ | "(?:\\.|[^"\\\r\n])*" | '[^'\r\n]*' ) (?= [\t\x20]* [.=] ) )
      | (?<string> "(?:\\.|[^"\\\r\n])*"? | '[^'\r\n]*'? )
      | (?<literal> \b(?:true|false)\b )
      | (?<value> \d{4}-\d\d-\d\d(?:[Tt\x20]\d\d:\d\d:\d\d(?:\.\d+)?(?:[Zz]|[+-]\d\d:\d\d)?)?
        | \d\d:\d\d:\d\d(?:\.\d+)? | 0(?:x[\da-fA-F_]+|o[0-7_]+|b[01_]+)
        | [+-]?(?:inf|nan|[\d_]+(?:\.[\d_]+)?(?:[eE][+-]?[\d_]+)?) )
      """####)

  public func spans(in source: String) -> [SyntaxSpan] {
    var spans: [SyntaxSpan] = []
    Self.tokens.enumerateMatches(in: source, range: NSRange(source.startIndex..., in: source)) {
      match, _, stop in
      if Task.isCancelled {
        stop.pointee = true
        return
      }
      guard let match else { return }
      func has(_ name: String) -> Bool { match.range(withName: name).location != NSNotFound }
      let kind: SyntaxSpan.Kind
      if has("comment") {
        kind = .comment
      } else if has("table") {
        kind = .heading
      } else if has("key") {
        kind = .identifier
      } else if has("literal") {
        kind = .keyword
      } else if has("value") {
        kind = .number
      } else {
        kind = .string
      }
      spans.append(SyntaxSpan(match.range, kind))
    }
    return spans
  }
}
