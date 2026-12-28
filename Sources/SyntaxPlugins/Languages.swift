extension TokenSyntax {
  public static let rust = TokenSyntax(
    "rust",
    [
      lineComment, blockComment, doubleQuoted, binding("let"),
      (.literal, #"\b(?:true|false)\b"#),
      keywords(
        "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while"
      ),
      number, call, (.identifier, #"\b\p{Lu}\w*"#),
    ])
  public static let swift = TokenSyntax(
    "swift",
    [
      lineComment, blockComment,
      (.string, ####"(?<!#)(?<hash>#++)(?<quote>"""|")[\s\S]*?\k<quote>\k<hash>"####),
      (.string, ####""""(?:\\[\s\S]|(?!""")[^\\])*+(?:"""|\z)"####),
      doubleQuoted, binding("let"),
      (.literal, #"\b(?:true|false|nil)\b"#),
      (.marker, #"[@#]\w+"#),
      (.identifier, #"`[^`\r\n]+`"#),
      keywords(
        """
        actor any as associatedtype async await borrowing break case catch class consume consuming
        continue convenience copy default defer deinit didSet do dynamic each else enum extension
        fallthrough fileprivate final for func get guard if import in indirect infix init inout
        internal is isolated lazy let macro mutating nonisolated nonmutating open operator
        optional override package postfix precedencegroup prefix private protocol public repeat
        required rethrows return self Self set some static struct subscript super switch throw throws
        try typealias unowned var weak where while willSet
        """),
      number, call, (.constant, #"\b[A-Z][A-Z_0-9]*_[A-Z_0-9]+\b"#), (.identifier, #"\b\p{Lu}\w*"#),
    ])

  public static let eiffel = TokenSyntax(
    "eiffel",
    [
      (.comment, #"--[^\r\n]*"#),
      (.string, #""\[\h*\R[\s\S]*?(?:\]\x22|\z)"#),
      (.string, #""(?:%[^\r\n]|[^"%\r\n])*+"?|'(?:%[^\r\n]|[^'%\r\n])*+'?"#),
      (.literal, #"(?i)\b(?:true|false|void)\b"#),
      keywords(
        """
        across agent alias all and as assign attached attribute check class convert create creation
        current debug deferred detached do else elseif end ensure expanded export external
        feature from frozen if implies indexing inherit inspect invariant like local loop not note
        obsolete old once only or precursor redefine reference rename require rescue result retry
        select separate some strip then tuple undefine until variant when xor
        """, ignoringCase: true),
      (.constant, #"\b\w+(?=\h*:\h*\w+\h*=\h*)"#),
      number, call, (.identifier, #"\b[A-Z][A-Z_0-9]*\b|\b\w+(?=\h*:)"#),
    ])

  public static let sql = TokenSyntax(
    "sql",
    [
      (.comment, #"--[^\r\n]*"#), blockComment,
      (.string, #"\$(?<tag>[a-zA-Z_]\w*|)\$[\s\S]*?(?:\$\k<tag>\$|\z)"#),
      (.string, #"'(?:''|[^'])*+'?"#),
      (.identifier, #""(?:""|[^"])*+"?|`[^`]*`|\[[^\]\r\n]*\]"#),
      (.literal, #"(?i)\b(?:true|false|null)\b"#),
      keywords(
        """
        add all alter analyze and any as asc begin between bigint boolean by cascade case cast
        check column commit conflict constraint create cross current_date current_timestamp database
        date default delete desc distinct do drop else end except exists explain fetch filter
        first float foreign from full function grant group having if in index inner insert int integer
        intersect into is join key left like limit natural not nothing nulls numeric offset on
        or order outer over partition primary real recursive references replace returning right
        rollback row rows schema select set table temporary text then time timestamp transaction
        union unique update using values varchar view when where window with
        """, ignoringCase: true),
      (.marker, #"\$\d+|(?<!:):\w+|\?"#), number, call,
    ])
}
