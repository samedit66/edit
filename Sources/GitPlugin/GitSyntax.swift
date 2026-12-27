import Foundation
import PluginAPI

public struct GitMessageSyntax: SyntaxProvider {
  public let id = "git.message"
  public init() {}

  public func spans(in source: String) -> [SyntaxSpan] {
    var subject = true
    return highlights(in: source) { line, mark in
      if subject {
        mark(line, .heading)
        subject = false
      } else if let trailer = line.prefixMatch(of: #/[a-zA-Z][a-zA-Z0-9-]*:/#) {
        mark(trailer.output, .keyword)
      }
    }
  }
}

public struct GitRebaseSyntax: SyntaxProvider {
  public let id = "git.rebase"
  public init() {}

  public func spans(in source: String) -> [SyntaxSpan] {
    highlights(in: source) { line, mark in
      let fields = line.split(maxSplits: 3, whereSeparator: { $0.isWhitespace })
      guard let command = fields.first else { return }
      switch command {
      case "pick", "p", "reword", "r", "edit", "e", "squash", "s", "fixup", "f", "drop", "d",
        "merge", "m":
        mark(command, .keyword)
        var args = fields.dropFirst()
        if args.first == "-C" || args.first == "-c" {
          mark(args.removeFirst(), .marker)
        }
        if let hash = args.first, hash.wholeMatch(of: #/[0-9a-fA-F]{4,64}/#) != nil {
          mark(hash, .number)
        }
      case "exec", "x", "break", "b", "label", "l", "reset", "t", "update-ref", "u", "noop":
        mark(command, .keyword)
      default: break
      }
    }
  }
}

private func highlights(
  in source: String, parse: (Substring, (Substring, SyntaxSpan.Kind) -> Void) -> Void
) -> [SyntaxSpan] {
  var spans: [SyntaxSpan] = []
  func mark(_ token: Substring, _ kind: SyntaxSpan.Kind) {
    spans.append(SyntaxSpan(NSRange(token.startIndex..<token.endIndex, in: source), kind))
  }
  for raw in source.lazy.split(whereSeparator: { $0.isNewline }) {
    if Task.isCancelled { return [] }
    let line = source[raw.startIndex..<raw.endIndex].drop(while: { $0.isWhitespace })
    guard !line.isEmpty else { continue }
    if line.first == "#" {
      mark(line, .comment)
    } else {
      parse(line, mark)
    }
  }
  return spans
}
