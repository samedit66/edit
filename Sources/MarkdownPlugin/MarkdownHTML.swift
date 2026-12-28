import Foundation
import PluginAPI
import cmark_gfm
import cmark_gfm_extensions

enum MarkdownHTML {
  typealias Highlighter = @Sendable (String, String) -> [SyntaxSpan]

  static func render(_ source: String, highlight: Highlighter = { _, _ in [] }) -> String {
    cmark_gfm_core_extensions_ensure_registered()
    let options = CMARK_OPT_FOOTNOTES | CMARK_OPT_UNSAFE
    let parser = cmark_parser_new(options)
    defer { cmark_parser_free(parser) }
    for name in ["table", "tasklist", "autolink", "strikethrough", "tagfilter"] {
      cmark_parser_attach_syntax_extension(parser, cmark_find_syntax_extension(name))
    }
    cmark_parser_feed(parser, source, source.utf8.count)
    let root = cmark_parser_finish(parser)
    defer { cmark_node_free(root) }
    let iterator = cmark_iter_new(root)
    defer { cmark_iter_free(iterator) }
    while true {
      let event = cmark_iter_next(iterator)
      if event == CMARK_EVENT_DONE { break }
      if Task.isCancelled { return "" }
      guard let node = cmark_iter_get_node(iterator) else { continue }
      if event == CMARK_EVENT_EXIT {
        if cmark_node_get_type(node) == CMARK_NODE_BLOCK_QUOTE, cmark_node_parent(node) == root {
          alert(node)
        }
        continue
      }
      switch cmark_node_get_type(node) {
      case CMARK_NODE_TEXT:
        let text = String(cString: cmark_node_get_literal(node))
        if text.contains(":") {
          let result = text.replacing(#/:([a-zA-Z0-9_+-]+):/#) { match in
            emoji[String(match.1)] ?? String(match.0)
          }
          cmark_node_set_literal(node, result)
        }
      case CMARK_NODE_CODE_BLOCK:
        var code = String(cString: cmark_node_get_literal(node))
        if code.last == "\n" { code.removeLast() }
        let info = String(cString: cmark_node_get_fence_info(node))
        let language = info.split(whereSeparator: \.isWhitespace).first?.lowercased() ?? ""
        let html = highlighted(code, spans: highlight(language, code))
        let block = cmark_node_new(CMARK_NODE_HTML_BLOCK)
        cmark_node_set_literal(block, "<pre><code>\(html)</code></pre>")
        if cmark_node_replace(node, block) != 0 {
          cmark_node_free(node)
        } else {
          cmark_node_free(block)
        }
      default: break
      }
    }
    guard let html = cmark_render_html(root, options, cmark_parser_get_syntax_extensions(parser))
    else { return "" }
    defer { free(html) }
    return String(cString: html)
  }

  // Unicode aliases from github/gemoji v4.1.0, distributed with its MIT license.
  private static let emoji: [String: String] = {
    guard let url = Bundle.module.url(forResource: "emoji", withExtension: "json"),
      let data = try? Data(contentsOf: url)
    else { return [:] }
    return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
  }()

  private static func alert(_ quote: UnsafeMutablePointer<cmark_node>) {
    guard let paragraph = cmark_node_first_child(quote),
      cmark_node_get_type(paragraph) == CMARK_NODE_PARAGRAPH,
      let marker = cmark_node_first_child(paragraph),
      cmark_node_get_type(marker) == CMARK_NODE_TEXT
    else { return }
    let title: String
    let icon: String
    switch String(cString: cmark_node_get_literal(marker)).uppercased() {
    case "[!NOTE]": (title, icon) = ("Note", "ⓘ")
    case "[!TIP]": (title, icon) = ("Tip", "☼")
    case "[!IMPORTANT]": (title, icon) = ("Important", "❕︎")
    case "[!WARNING]": (title, icon) = ("Warning", "⚠︎")
    case "[!CAUTION]": (title, icon) = ("Caution", "⊘")
    default: return
    }
    if let next = cmark_node_next(marker) {
      let kind = cmark_node_get_type(next)
      guard kind == CMARK_NODE_SOFTBREAK || kind == CMARK_NODE_LINEBREAK else { return }
      cmark_node_free(next)
    }
    cmark_node_free(marker)
    if cmark_node_first_child(paragraph) == nil { cmark_node_free(paragraph) }
    cmark_node_set_type(quote, CMARK_NODE_CUSTOM_BLOCK)
    cmark_node_set_on_enter(
      quote,
      """
      <div class="alert \(title.lowercased())"><div class="alert-title">\(icon) \(title)</div>
      """)
    cmark_node_set_on_exit(quote, "</div>")
  }

  private static func highlighted(_ code: String, spans: [SyntaxSpan]) -> String {
    guard !spans.isEmpty else { return escape(code) }
    let text = NSMutableAttributedString(string: code)
    let key = NSAttributedString.Key("token")
    for span in spans {
      guard Range(span.range, in: code) != nil else { continue }
      let style: String
      switch span.kind {
      case .heading, .keyword: style = "keyword"
      case .strong: style = "strong"
      case .emphasis: style = "emphasis"
      case .function: style = "function"
      case .literal, .constant, .key, .atom: style = "value"
      case .marker, .identifier, .link: style = "identifier"
      case .code, .number: style = "number"
      case .comment, .punctuation: style = "comment"
      case .deletion: style = "deletion"
      case .addition: style = "addition"
      case .string: style = "string"
      case .embedded: continue
      }
      text.addAttribute(key, value: style, range: span.range)
    }
    var html = ""
    text.enumerateAttribute(key, in: NSRange(location: 0, length: text.length)) { value, range, _ in
      let part = escape((code as NSString).substring(with: range))
      if let style = value as? String {
        html += "<span class=\"\(style)\">\(part)</span>"
      } else {
        html += part
      }
    }
    return html
  }

  private static func escape(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }
}
