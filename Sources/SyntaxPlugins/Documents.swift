extension TokenSyntax {
  public static let yaml = TokenSyntax(
    "yaml",
    [
      (.marker, #"^(?:---|\.\.\.)(?=\s|$)|^\h*-(?=\h)"#),
      (.comment, #"(?<!\S)#[^\r\n]*"#),
      (.identifier, #"(?<![\w.-])[\p{L}\d_.-]+(?=:\s|:$)"#),
      (
        .string,
        #"[|>][+-]?[1-9]?\h*(?:#[^\r\n]*)?\R(?<indent> +)\S[^\r\n]*(?:\R(?:\k<indent>[^\r\n]*|\h*$))*"#
      ),
      doubleQuoted, (.string, #"'(?:''|[^'])*+'?"#),
      (.marker, #"[&*!][\w.-]+"#),
      (.keyword, #"(?i)(?<![^\s\[,])(?:true|false|null|~)(?=\s|[,}\]]|$)"#),
      (
        .number,
        #"(?<![\w.-])[-+]?(?:0x[\da-fA-F]+|0o[0-7]+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)(?![\w.-])"#
      ),
    ])

  public static let diff = TokenSyntax(
    "diff",
    [
      (.heading, #"^(?:diff |---\h|\+\+\+\h|Index: )[^\r\n]*"#),
      (.marker, #"^@@[^\r\n]*"#),
      (
        .comment,
        #"^(?:index |new file |deleted file |rename |similarity |old mode |new mode |\\ )[^\r\n]*"#
      ),
      (.addition, #"^\+[^\r\n]*"#),
      (.deletion, #"^-[^\r\n]*"#),
    ])
}
