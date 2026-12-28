extension TokenSyntax {
  public static let swift = TokenSyntax(
    "swift",
    [
      lineComment, blockComment,
      (.string, ####"(?<!#)(?<hash>#++)(?<quote>"""|")[\s\S]*?\k<quote>\k<hash>"####),
      (.string, ####""""(?:\\[\s\S]|(?!""")[^\\])*+(?:"""|\z)"####),
      doubleQuoted,
      (.marker, #"[@#]\w+"#),
      (.identifier, #"`[^`\r\n]+`"#),
      keywords(
        """
        actor any as associatedtype async await borrowing break case catch class consume consuming
        continue convenience copy default defer deinit didSet do dynamic each else enum extension
        fallthrough false fileprivate final for func get guard if import in indirect infix init inout
        internal is isolated lazy let macro mutating nil nonisolated nonmutating open operator
        optional override package postfix precedencegroup prefix private protocol public repeat
        required rethrows return self Self set some static struct subscript super switch throw throws
        true try typealias unowned var weak where while willSet
        """),
      number, call, (.identifier, #"\b\p{Lu}\w*"#),
    ])

  public static let eiffel = TokenSyntax(
    "eiffel",
    [
      (.comment, #"--[^\r\n]*"#),
      (.string, #""\[\h*\R[\s\S]*?(?:\]\x22|\z)"#),
      (.string, #""(?:%[^\r\n]|[^"%\r\n])*+"?|'(?:%[^\r\n]|[^'%\r\n])*+'?"#),
      keywords(
        """
        across agent alias all and as assign attached attribute check class convert create creation
        current debug deferred detached do else elseif end ensure expanded export external false
        feature from frozen if implies indexing inherit inspect invariant like local loop not note
        obsolete old once only or precursor redefine reference rename require rescue result retry
        select separate some strip then true tuple undefine until variant void when xor
        """, ignoringCase: true),
      number, (.identifier, #"\b[A-Z][A-Z_0-9]*\b|\b\w+(?=\h*[:(])"#),
    ])

  public static let sql = TokenSyntax(
    "sql",
    [
      (.comment, #"--[^\r\n]*"#), blockComment,
      (.string, #"\$(?<tag>[a-zA-Z_]\w*|)\$[\s\S]*?(?:\$\k<tag>\$|\z)"#),
      (.string, #"'(?:''|[^'])*+'?"#),
      (.identifier, #""(?:""|[^"])*+"?|`[^`]*`|\[[^\]\r\n]*\]"#),
      keywords(
        """
        add all alter analyze and any as asc begin between bigint boolean by cascade case cast
        check column commit conflict constraint create cross current_date current_timestamp database
        date default delete desc distinct do drop else end except exists explain false fetch filter
        first float foreign from full function grant group having if in index inner insert int integer
        intersect into is join key left like limit natural not nothing null nulls numeric offset on
        or order outer over partition primary real recursive references replace returning right
        rollback row rows schema select set table temporary text then time timestamp transaction
        true union unique update using values varchar view when where window with
        """, ignoringCase: true),
      (.marker, #"\$\d+|(?<!:):\w+|\?"#), number, call,
    ])
}
