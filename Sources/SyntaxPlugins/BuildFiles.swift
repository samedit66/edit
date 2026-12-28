extension TokenSyntax {
  public static let makefile = TokenSyntax(
    "makefile",
    [
      (.comment, #"(?<!\\)#[^\r\n]*"#),
      doubleQuoted, singleQuoted,
      (.constant, #"^[\w.-]+(?=\h*(?::{1,3}|[?!+])?=)"#),
      (.function, #"^[^#\s:=]+(?:\h+[^#\s:=]+)*(?=\h*:(?![:=]*=))"#),
      (
        .keyword,
        #"^(?:-?include|sinclude|define|endef|undefine|override|export|unexport|private|vpath|ifeq|ifneq|ifdef|ifndef|else|endif)\b"#
      ),
      (.identifier, #"\$(?:\([^()\r\n]*\)|\{[^{}\r\n]*\}|[@%<?^+*|\w$])"#),
      (.marker, #"(?::{1,3}|[?!+])?=|::?|(?<=^\t)[@+-]+"#),
    ])

  public static let justfile = TokenSyntax(
    "justfile",
    [
      (.comment, #"#[^\r\n]*"#),
      doubleQuoted, singleQuoted, (.string, #"\x60[^\x60\r\n]*\x60?"#),
      (.identifier, #"\{\{[^\r\n]*?\}\}"#),
      (.constant, #"[\w-]+(?=\h*:=)"#),
      (.function, #"^@?[\w-]+(?=\h*:(?!=))"#),
      (.keyword, #"^(?:alias|export|import\??|mod\??|set|unexport)(?=\h)"#),
      (.function, #"^@?[\w-]+(?=\h+[^#\r\n]*:(?!=))"#),
      (.marker, #"^\[[^\]\r\n]*\]|:=|:|="#),
      call, (.literal, #"\b(?:true|false)\b"#),
    ])
}
