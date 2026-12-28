import AppKit
import LanguageServer

extension Problem.Related {
  var positionLabel: String {
    let line = location.selectionRange.start.line
    let file = location.url.lastPathComponent
    return (0..<Int.max).contains(line) ? "\(file):\(line + 1)" : file
  }
}

enum DocumentationRenderer {
  // Preserve plain text, including type expressions, except paired inline code delimiters.
  @MainActor static func message(_ text: String, theme: Theme) -> NSAttributedString {
    let output = NSMutableAttributedString(
      string: text,
      attributes: [
        .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(theme.text),
      ])
    for match in text.matches(of: #/`([^`\n]+)`/#).reversed() {
      let code = NSAttributedString(
        string: String(match.1),
        attributes: [
          .font: Typography.font(13), .foregroundColor: NSColor(theme.accent),
        ])
      output.replaceCharacters(in: NSRange(match.range, in: text), with: code)
    }
    return output
  }

  @MainActor static func diagnostic(_ issue: Problem, theme: Theme) -> NSAttributedString {
    let output = NSMutableAttributedString()
    func append(_ value: String, _ font: NSFont, _ color: NSColor) {
      output.append(
        NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]))
    }
    let label = ["", "Error", "Warning", "Information", "Hint"][issue.severity]
    let color = [theme.text, theme.error, theme.warning, theme.accent, theme.muted][issue.severity]
    append(label, .boldSystemFont(ofSize: 13), NSColor(color))
    let source = [issue.source, issue.code].compactMap { $0 }.joined(separator: " · ")
    if !source.isEmpty { append("   " + source, .systemFont(ofSize: 12), NSColor(theme.text)) }
    append("\n\n", .systemFont(ofSize: 9), NSColor(theme.text))
    output.append(message(issue.message, theme: theme))
    if !issue.related.isEmpty {
      append("\n\nRelated information", .boldSystemFont(ofSize: 12), NSColor(theme.text))
      for info in issue.related {
        append("\n\(info.positionLabel)   ", .systemFont(ofSize: 12), NSColor(theme.accent))
        append(info.message, .systemFont(ofSize: 12), NSColor(theme.text))
      }
    }
    return output
  }

  @MainActor static func render(message: String?, contents: [HoverContent], theme: Theme)
    -> NSAttributedString
  {
    let output = NSMutableAttributedString()
    let normal = NSFont.systemFont(ofSize: 13)
    let mono = Typography.font(13)
    func append(_ value: String, _ font: NSFont, _ color: NSColor) {
      output.append(
        NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: color]))
    }
    func block(_ value: String, code: Bool = false, markdown: Bool = false) {
      let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { return }
      if output.length > 0 { append("\n\n", normal, NSColor(theme.text)) }
      if code {
        append(trimmed, mono, NSColor(theme.accent))
        return
      }
      guard markdown else {
        append(trimmed, normal, NSColor(theme.text))
        return
      }
      let lines = trimmed.components(separatedBy: "\n").filter {
        !["---", "***", "___"].contains($0.trimmingCharacters(in: .whitespaces))
      }
      for (i, line) in lines.enumerated() {
        if i > 0 { append("\n", normal, NSColor(theme.text)) }
        let source = line.hasPrefix("- ") || line.hasPrefix("* ") ? "• " + line.dropFirst(2) : line
        guard
          let rich = try? AttributedString(
            markdown: String(source),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else {
          append(line, normal, NSColor(theme.text))
          continue
        }
        for run in rich.runs {
          let intent = run.inlinePresentationIntent ?? []
          var font = intent.contains(.code) ? mono : normal
          if intent.contains(.stronglyEmphasized) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
          }
          if intent.contains(.emphasized) {
            font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
          }
          append(
            String(rich[run.range].characters), font,
            NSColor(intent.contains(.code) ? theme.accent : theme.text))
        }
      }
    }
    if let message { block(message) }
    for content in contents {
      switch content {
      case .text(let value): block(value)
      case .code(let value): block(value, code: true)
      case .markdown(let value):
        var fence: String?
        var lines: [String] = []
        for line in value.components(separatedBy: "\n") {
          let marker = String(line.trimmingCharacters(in: .whitespaces).prefix(3))
          if marker == fence || (fence == nil && (marker == "```" || marker == "~~~")) {
            block(lines.joined(separator: "\n"), code: fence != nil, markdown: fence == nil)
            lines.removeAll()
            fence = fence == nil ? marker : nil
          } else {
            lines.append(line)
          }
        }
        block(lines.joined(separator: "\n"), code: fence != nil, markdown: fence == nil)
      }
    }
    return output
  }
}
