import AppKit
import LanguageServer

enum DocumentationRenderer {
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
      let lines = trimmed.components(separatedBy: "\n")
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
