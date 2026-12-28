extension TokenSyntax {
  public static let editorConfig = TokenSyntax(
    "editorconfig",
    [
      (.comment, #"^\h*[#;][^\r\n]*"#),
      (.heading, #"^\h*\[[^\r\n]*\]\h*$"#),
      (.identifier, #"^\h*[^=\s][^=\r\n]*?(?=\h*=)"#),
      (.marker, #"="#),
      (.keyword, #"(?i)\b(?:true|false|unset|tab|space|lf|crlf|cr|utf-8-bom|utf-8)\b(?=\h*$)"#),
      (.number, #"\d+(?=\h*$)"#),
      (.string, #"[^\s=][^\r\n]*"#),
    ])

  public static let yaml = TokenSyntax(
    "yaml",
    [
      (.marker, #"^(?:---|\.\.\.)(?=\s|$)|^\h*-(?=\h)"#),
      (.comment, #"(?<!\S)#[^\r\n]*"#),
      (.key, #"(?<![\w.-])[\p{L}\d_.-]+(?=:\s|:$)"#),
      (
        .string,
        #"[|>][+-]?[1-9]?\h*(?:#[^\r\n]*)?\R(?<indent> +)\S[^\r\n]*(?:\R(?:\k<indent>[^\r\n]*|\h*$))*"#
      ),
      doubleQuoted, (.string, #"'(?:''|[^'])*+'?"#),
      (.marker, #"[&*!][\w.-]+"#),
      (.literal, #"(?i)(?<![^\s\[,])(?:true|false|null|~)(?=\s|[,}\]]|$)"#),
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
