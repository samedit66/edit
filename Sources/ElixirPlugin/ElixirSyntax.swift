import Foundation
import PluginAPI

public struct ElixirSyntax: SyntaxProvider {
  public let id = "elixir.syntax"
  public init() {}

  // Consume literals first so # inside strings and heredocs never starts a comment.
  private static let tokens = try! NSRegularExpression(
    pattern: ####"""
      (?x)
      (?<comment> \#[^\r\n]* )
      | (?<literal>
          (?: ~[a-zA-Z]+ )? (?:
            (?<quote>"""|''') (?: \\[\s\S] | (?!\k<quote>)[^\\] )* (?:\k<quote>|\z)
            | " (?: \\[^\r\n] | [^"\\\r\n] )* "?
            | ' (?: \\[^\r\n] | [^'\\\r\n] )* '?
          )
          | ~[a-zA-Z]+ (?:
            / (?: \\[^\r\n] | [^/\\\r\n] )* /
            | \{ (?: \\[^\r\n] | [^}\\\r\n] )* \}
            | \[ (?: \\[^\r\n] | [^\]\\\r\n] )* \]
            | \( (?: \\[^\r\n] | [^)\\\r\n] )* \)
          ) [a-zA-Z]*
        )
      | (?<atom>
            (?<!:) : (?: " (?: \\[^\r\n] | [^"\\\r\n] )* "? | ' (?: \\[^\r\n] | [^'\\\r\n] )* '? )
          | (?<!:) : [\p{L}_][\p{L}\p{N}_@]* [!?]?
          | \b[\p{L}_][\p{L}\p{N}_]* [!?]? : (?!:)
          | (?<![.@]) \b(?:true|false|nil)\b (?![!?])
        )
      | (?<keyword>
          (?<![.@]) \b(?:after|alias|and|case|catch|cond|def|defdelegate|defexception|
          defguardp?|defimpl|defmacrop?|defmodule|defoverridable|defp|defprotocol|defstruct|
          do|else|end|fn|for|if|import|in|not|or|quote|raise|receive|require|
          rescue|reraise|super|try|unless|unquote|unquote_splicing|use|when|with)\b (?![!?])
        )
      | (?<number> \b(?:0x[\da-fA-F_]+|0b[01_]+|0o[0-7_]+|\d[\d_]*(?:\.\d[\d_]*)?(?:[eE][+-]?[\d_]+)?)\b )
      | @ (?:doc|moduledoc|typedoc|spec|typep?|opaque|callback|macrocallback|behaviour|impl|compile|derive|enforce_keys|before_compile|after_compile|on_load|deprecated|dialyzer)\b
      | (?<constant> @[\p{L}_][\p{L}\p{N}_]* )
      | \b[A-Z]\w*(?:\.[A-Z]\w*)*
      | (?<function> \b[\p{L}_][\p{L}\p{N}_]*[!?]?(?=[ \t]*\() )
      | (?<punctuation> ::? | [.,;(){}\[\]|&%<>=+*/-]+ )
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
      if match.range(withName: "comment").location != NSNotFound {
        kind = .comment
      } else if match.range(withName: "literal").location != NSNotFound {
        kind = .string
      } else if match.range(withName: "atom").location != NSNotFound {
        kind = .atom
      } else if match.range(withName: "constant").location != NSNotFound {
        kind = .constant
      } else if match.range(withName: "function").location != NSNotFound {
        kind = .function
      } else if match.range(withName: "punctuation").location != NSNotFound {
        kind = .punctuation
      } else if match.range(withName: "keyword").location != NSNotFound {
        kind = .keyword
      } else if match.range(withName: "number").location != NSNotFound {
        kind = .number
      } else {
        kind = .identifier
      }
      spans.append(SyntaxSpan(match.range, kind))
    }
    return spans
  }
}
