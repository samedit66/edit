extension TokenSyntax {
  public static let javascript = script(typed: false)
  public static let typescript = script(typed: true)

  private static func script(typed: Bool) -> TokenSyntax {
    var words = """
      as async await break case catch class const continue debugger default delete do else export
      extends false finally for from function get if import in instanceof let new null of return
      set static super switch this throw true try typeof undefined var void while with yield
      """
    if typed {
      words += """

        abstract any asserts bigint boolean declare enum implements infer interface is keyof module
        namespace never number object override private protected public readonly require satisfies
        string symbol type unique unknown using
        """
    }
    return TokenSyntax(
      typed ? "typescript" : "javascript",
      [
        (.comment, #"^#![^\r\n]*"#), lineComment, blockComment,
        doubleQuoted, singleQuoted,
        (.string, #"`(?:\\[\s\S]|[^`\\])*+`?"#),
        (
          .string,
          #"(?<=[=(:,!&|?;\[])\h*/(?:\\[^\r\n]|\[(?:\\.|[^\]\\\r\n])*+\]|[^/\\\[\r\n])++/[dgimsuvy]*"#
        ),
        (.marker, #"@[$\w.]+"#),
        (.identifier, #"(?<=<)/?[a-zA-Z_$][\w$.-]*(?=[\s/>])"#),
        (.identifier, #"\b[\w$-]+(?=\h*=\h*["'{])"#),
        keywords(words), number, call,
        (.identifier, #"\b[A-Z][\w$]*"#),
      ])
  }

  public static let css = TokenSyntax(
    "css",
    [
      blockComment, (.comment, #"(?<!:)//[^\r\n]*"#), doubleQuoted, singleQuoted,
      (.keyword, #"@[\w-]+|!important\b"#),
      (.number, #"#(?:[\da-fA-F]{3,4}|[\da-fA-F]{6}|[\da-fA-F]{8})\b"#),
      (.number, #"(?<![\w-])[+-]?(?:\d*\.\d+|\d+)(?:[a-zA-Z]+|%)?"#),
      (.identifier, #"[$.#][\w-]+|--[\w-]+"#),
      (.keyword, #"(?<![\w-])-?[a-zA-Z_][\w-]*(?=\h*:)"#),
      (.marker, #"::?[a-zA-Z_-][\w-]*"#),
      (.identifier, #"\b[\w-]+(?=\h*[{,(])"#),
    ])
}
