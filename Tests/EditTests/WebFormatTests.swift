import HTMLPlugin
import JSONPlugin
import PluginAPI
import SwiftUI
import TOMLPlugin
import Testing
import WebKit

@testable import MarkdownPlugin
@testable import edit

private func tokens(_ source: String, _ syntax: any SyntaxProvider, _ kind: SyntaxSpan.Kind)
  -> [String]
{
  ExtensionRegistry.builtins.highlights(for: source, using: syntax)
    .filter { $0.kind == kind }.map { (source as NSString).substring(with: $0.range) }
}

extension ProjectTests {
  @Test func webDocuments() throws {
    defer { cleanup() }
    for ext in ["json", "toml", "HTML", "htm"] {
      let url = root.appendingPathComponent("file." + ext)
      try Data().write(to: url)
      var document = try Document(url)
      let id = ext.hasPrefix("h") || ext == "HTML" ? "html" : ext
      #expect(document.format?.syntax?.id == id + ".syntax")
      #expect((document.format?.preview != nil) == (id == "html"))
      try document.save("🌊\r\n")
      #expect(try Document(url).text == "🌊\r\n")
    }
  }
}

@Test func jsonTokens() {
  let source = #"{"🌊": "true \"test\"", "list" : [-1.25e+2, true, false, null]}"#
  #expect(tokens(source, JSONSyntax(), .key) == ["\"🌊\"", "\"list\""])
  #expect(tokens(source, JSONSyntax(), .number) == ["-1.25e+2"])
  #expect(tokens(source, JSONSyntax(), .literal) == ["true", "false", "null"])
  #expect(tokens(source, JSONSyntax(), .string) == [#""true \"test\"""#])
}

@Test func tomlTokens() {
  let source = """
    [[products]] # header
    name.en = 'a # b'
    enabled = true
    price = 3.14
    delta = -2.0e-3
    created = 2026-03-15T10:20:30Z
    description = \"\"\"
    # text
    \"\"\"
    """
  #expect(tokens(source, TOMLSyntax(), .heading) == ["[[products]]"])
  #expect(tokens(source, TOMLSyntax(), .comment) == ["# header"])
  #expect(
    tokens(source, TOMLSyntax(), .key) == [
      "name", "en", "enabled", "price", "delta", "created", "description",
    ])
  #expect(tokens(source, TOMLSyntax(), .number) == ["3.14", "-2.0e-3", "2026-03-15T10:20:30Z"])
  #expect(tokens(source, TOMLSyntax(), .literal) == ["true"])
  #expect(tokens(source, TOMLSyntax(), .string).count == 2)
}

@Test func htmlTokens() {
  let source = "<!-- <b> -->\n<div title='🌊 >' hidden>&amp;</div>"
  #expect(tokens(source, HTMLSyntax(), .keyword) == ["div", "div"])
  #expect(tokens(source, HTMLSyntax(), .identifier) == ["title", "hidden"])
  #expect(tokens(source, HTMLSyntax(), .string) == ["'🌊 >'"])
  #expect(tokens(source, HTMLSyntax(), .comment) == ["<!-- <b> -->"])
  #expect(tokens(source, HTMLSyntax(), .marker) == ["&amp;"])
}

@Test func markdownWebFormats() throws {
  let source = """
    # Hello
    **Bold** <i>Hi</i> `<u>`

    <div>🌊</div>

    ```html
    <br>
    ```
    ```json
    {"x":null}
    ```
    ```toml
    x = true
    ```
    """
  #expect(
    tokens(source, MarkdownSyntax(), .keyword) == ["i", "i", "div", "div", "br"])
  #expect(tokens(source, MarkdownSyntax(), .literal) == ["null", "true"])
  let html = MarkdownHTML.render(source)
  #expect(html.contains("<h1>Hello</h1>"))
  #expect(html.contains("<strong>Bold</strong> <i>Hi</i> <code>&lt;u&gt;</code>"))
  #expect(html.contains("<div>🌊</div>"))
  #expect(html.contains("<pre><code>&lt;br&gt;</code></pre>"))
  #expect(MarkdownHTML.render("`<i>`\n\n~~~html\n<p>Hi</p>\n~~~").contains("&lt;p&gt;Hi&lt;/p&gt;"))
}

// Keep WebKit startup off the main thread of the other AppKit tests.
@Test func htmlPreviewLoads() async {
  await #expect(processExitsWith: .success) {
    try await checkHTMLPreview()
  }
}

@MainActor private func checkHTMLPreview() async throws {
  _ = NSApplication.shared
  let context = PluginContext(fontSize: 16, accent: .blue)
  let view = HTMLPreview().preview(
    source: "<title>Static</title><script>document.title='Changed'</script><p>Hello</p>",
    context: context)
  let host = NSHostingView(rootView: view)
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 500, height: 300), styleMask: .titled,
    backing: .buffered, defer: false)
  window.contentView = host
  window.orderFront(nil)
  defer { window.orderOut(nil) }
  func browser(_ view: NSView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    for child in view.subviews { if let web = browser(child) { return web } }
    return nil
  }
  for _ in 0..<100 where browser(host)?.title != "Static" {
    try await Task.sleep(for: .milliseconds(50))
  }
  let web = try #require(browser(host))
  try #require(web.title == "Static")
  try #require(!web.configuration.defaultWebpagePreferences.allowsContentJavaScript)
  try #require(!web.configuration.websiteDataStore.isPersistent)
}
