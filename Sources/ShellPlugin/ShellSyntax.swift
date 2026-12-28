import Foundation
import PluginAPI

public struct ShellSyntax: SyntaxProvider {
  public let id = "shell.syntax"
  public init() {}

  private static let tokens = try! NSRegularExpression(
    pattern: ####"""
      (?x)
      (?<comment> (?:^|(?<=[\s;|&()])) \#[^\r\n]* )
      | (?<quote> "(?:\\[\s\S]|[^"\\])*"? | '[^']*'? | \x60(?:\\[\s\S]|[^\x60\\])*\x60? )
      | (?<variable> \$ (?: \{[^}\r\n]*\} | [a-zA-Z_]\w* | [0-9@*?\#$!-] ) )
      | (?<assign> \b[a-zA-Z_]\w*(?=\+?=) )
      | (?<operator> && | \|\| | \$\( | [;|&()\r\n] )
      | (?<redirect> [0-9]* (?: >>? | <<<? ) &? )
      | (?<escape> \\(?:\r\n|[\s\S]) )
      | (?<word> [^\s;|&()<>\\'"$\x60=]+ )
      """####)
  private static let keywords: Set<String> = [
    "if", "then", "elif", "else", "fi", "for", "in", "do", "done", "while", "until",
    "case", "esac", "function", "select", "time", "coproc", "repeat", "foreach", "end",
    "export", "local", "declare", "readonly", "typeset", "unset", "return", "break",
    "continue", "exit", "source", "exec", "eval", "alias", "set", "trap", "!", "{", "}",
  ]

  public func spans(in source: String) -> [SyntaxSpan] {
    let text = source as NSString
    var result: [SyntaxSpan] = []
    var command = true
    var assignment = false
    var previousEnd = 0
    Self.tokens.enumerateMatches(in: source, range: NSRange(location: 0, length: text.length)) {
      match, _, stop in
      if Task.isCancelled {
        stop.pointee = true
        return
      }
      guard let match else { return }
      let range = match.range
      let value = text.substring(with: range)
      if assignment && range.location > previousEnd {
        let gap = text.substring(
          with: NSRange(location: previousEnd, length: range.location - previousEnd))
        if gap.contains(where: \.isWhitespace) { assignment = false }
      }
      defer { previousEnd = NSMaxRange(range) }
      func has(_ name: String) -> Bool { match.range(withName: name).location != NSNotFound }
      let kind: SyntaxSpan.Kind
      if has("comment") {
        kind = .comment
      } else if has("operator") {
        command = true
        assignment = false
        if value == "\n" || value == "\r" { return }
        kind = .marker
      } else if has("redirect") {
        kind = .marker
      } else if has("escape") {
        return
      } else if has("assign") {
        assignment = true
        kind = value == value.uppercased() ? .constant : .identifier
      } else if has("variable") {
        kind =
          value.contains(where: \.isUppercase) && value == value.uppercased()
          ? .constant : .identifier
      } else if has("quote") {
        kind = .string
      } else if value == "true" || value == "false" {
        kind = .literal
        if !assignment { command = false }
      } else if Self.keywords.contains(value) {
        kind = .keyword
        command = true
      } else if value.allSatisfy(\.isNumber) {
        kind = .number
      } else if command && !assignment {
        kind = .identifier
        command = false
      } else if value.hasPrefix("-") && value.count > 1 {
        kind = .marker
      } else {
        return
      }
      result.append(SyntaxSpan(range, kind))
    }
    return result
  }
}

public struct ShellSessionSyntax: SyntaxProvider {
  public let id = "shell.session"
  public init() {}

  private static let prompt = try! NSRegularExpression(
    pattern:
      #"(?m)^[ \t]*(?:(?:[\w.-]+@[\w.-]+(?::[^\s]*|[ \t]+\S+[ \t]+)?|\[[^\]\r\n]+\])?[$%#]|❯|➜|λ)[ \t]+"#
  )

  public func spans(in source: String) -> [SyntaxSpan] {
    let text = source as NSString
    let full = NSRange(location: 0, length: text.length)
    let shell = ShellSyntax()
    guard Self.prompt.firstMatch(in: source, range: full) != nil else {
      return shell.spans(in: source)
    }
    var result: [SyntaxSpan] = []
    var cursor = 0
    var continuation = false
    while cursor < text.length {
      if Task.isCancelled { return [] }
      var end = 0
      var next = 0
      text.getLineStart(
        nil, end: &next, contentsEnd: &end, for: NSRange(location: cursor, length: 0))
      let line = NSRange(location: cursor, length: end - cursor)
      cursor = next
      let value = text.substring(with: line)
      let local = NSRange(location: 0, length: line.length)
      let prefix: Int
      if let match = Self.prompt.firstMatch(in: value, range: local) {
        prefix = match.range.length
      } else if continuation {
        prefix = value.hasPrefix("> ") ? 2 : 0
      } else {
        continue
      }
      let start = line.location + prefix
      if prefix > 0 {
        result.append(SyntaxSpan(NSRange(location: line.location, length: prefix), .marker))
      }
      let input = text.substring(with: NSRange(location: start, length: end - start))
      continuation = input.hasSuffix("\\") && !input.hasSuffix("\\\\")
      for span in shell.spans(in: input) {
        result.append(
          SyntaxSpan(
            NSRange(location: start + span.range.location, length: span.range.length), span.kind))
      }
    }
    return result
  }
}
