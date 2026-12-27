import Foundation

extension Block {
  // Foundation distinguishes actual HTML from examples, code spans and escaped tags.
  static func htmlPreview(_ blocks: [Block]) -> String? {
    guard
      blocks.contains(where: { block in
        block.text.runs.contains { run in
          let intent = run.inlinePresentationIntent ?? []
          return intent.contains(.inlineHTML) || intent.contains(.blockHTML)
        }
      })
    else { return nil }

    return blocks.map { block in
      if block.rule { return "<hr>" }
      if block.code { return "<pre><code>\(escape(String(block.text.characters)))</code></pre>" }
      var content = ""
      var raw = false
      for run in block.text.runs {
        let intent = run.inlinePresentationIntent ?? []
        let text = String(block.text[run.range].characters)
        if intent.contains(.blockHTML) || intent.contains(.inlineHTML) {
          if intent.contains(.blockHTML) { raw = true }
          content += text
          continue
        }
        var part = escape(text)
        if intent.contains(.lineBreak) { part = "<br>" }
        if intent.contains(.code) { part = "<code>\(part)</code>" }
        if intent.contains(.stronglyEmphasized) { part = "<strong>\(part)</strong>" }
        if intent.contains(.emphasized) { part = "<em>\(part)</em>" }
        if intent.contains(.strikethrough) { part = "<del>\(part)</del>" }
        if let url = run.link, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
          part = "<a href=\"\(escape(url.absoluteString))\">\(part)</a>"
        }
        content += part
      }
      if raw { return content }
      if let level = block.heading { return "<h\(level)>\(content)</h\(level)>" }
      if block.quote { return "<blockquote>\(content)</blockquote>" }
      if !block.marker.isEmpty {
        return "<div style=\"margin-left:\(block.depth)em\">\(block.marker) \(content)</div>"
      }
      return "<p>\(content)</p>"
    }.joined(separator: "\n")
  }

  private static func escape(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
  }
}
