import PluginAPI
import SwiftUI
import Testing
import WebKit

@testable import MarkdownPlugin
@testable import edit

@Test func markdownGFM() {
  let html = MarkdownHTML.render(
    """
    | A | B | C |
    | :- | :-: | -: |
    | **x** || a\\|b |

    3. first

       second

       - [X] done
       - [ ] later

    > outer
    >
    > > inner

    <details><summary>More</summary>

    ~~deleted~~ :rocket: `:rocket:` :unknown: www.example.org

    </details>

    Footnote[^one]

    [^one]: first

        next
    """)
  for part in [
    "<table>", "align=\"center\"", "align=\"right\"", "<strong>x</strong>", "a|b",
    "<ol start=\"3\">", "<p>second</p>", "checked=\"\"", "<details>", "<del>deleted</del>",
    "🚀 <code>:rocket:</code> :unknown:", "http://www.example.org", "data-footnote-ref",
    "data-footnote-backref", "<p>next",
  ] {
    #expect(html.contains(part), "Missing \(part) in \(html)")
  }
  #expect(html.components(separatedBy: "<td").count == 4)
  #expect(html.components(separatedBy: "<blockquote>").count == 3)
  #expect(html.components(separatedBy: "disabled=\"\"").count == 3)
}

@Test(arguments: ["NOTE", "TIP", "IMPORTANT", "WARNING", "CAUTION"])
func markdownAlert(_ name: String) {
  let html = MarkdownHTML.render("> [!\(name)]\n> **Body**\n>\n> - item\n\n> [!\(name)]")
  #expect(html.components(separatedBy: "class=\"alert \(name.lowercased())\"").count == 3)
  #expect(html.contains("<strong>Body</strong>"))
  #expect(html.contains("<li>item</li>"))
  #expect(!html.contains("[!"))
}

@Test func markdownLiteralExamples() {
  let html = MarkdownHTML.render(
    """
    > [!OTHER]
    > unknown

    > > [!WARNING]
    > > nested

    ```py
    return "<tag> :rocket:"
    ```

    <script>alert('no')</script>
    """
  ) { language, code in
    guard let syntax = ExtensionRegistry.builtins.embeddedSyntax[language] else { return [] }
    return syntax.spans(in: code)
  }
  #expect(html.contains("[!OTHER]"))
  #expect(html.contains("[!WARNING]"))
  #expect(html.contains("<span class=\"keyword\">return</span>"))
  #expect(html.contains("&lt;tag&gt; :rocket:"))
  #expect(!html.contains("<script>"))
}

extension ProjectTests {
  @Test func markdownFiles() throws {
    defer { cleanup() }
    let files = MarkdownFiles(root: root, file: file)
    #expect(files.resolve(files.base) == file)
    #expect(throws: URLError.self) { try files.image(files.base) }
    let outside = try ProjectTests()
    defer { outside.cleanup() }
    try FileManager.default.createSymbolicLink(
      at: root.appending(path: "escape"), withDestinationURL: outside.root)
    #expect(
      files.resolve(URL(string: "../escape/notes/server.txt", relativeTo: files.base)!.absoluteURL)
        == nil)
    #expect(files.resolve(outside.file) == nil)
  }

  @Test @MainActor func markdownLinkedDocument() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    let url = root.appending(path: "Guide.md")
    try Data("# Hello".utf8).write(to: url)
    model.open(file)
    model.openPreviewLink(url, fragment: "hello")
    #expect(model.showingPreview)
    #expect(model.previewFragment == "hello")
    model.switchView(preview: false)
    #expect(model.previewFragment == nil)
  }
}

@Test func markdownPreviewLoads() async {
  await #expect(processExitsWith: .success) {
    try await checkMarkdownPreview()
  }
}

@MainActor private func checkMarkdownPreview() async throws {
  _ = NSApplication.shared
  let project = try ProjectTests()
  defer { project.cleanup() }
  let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="32" height="10"></svg>"#
  try Data(svg.utf8).write(to: project.root.appending(path: "test badge.svg"))
  var plugin = PluginContext(fontSize: 16, accent: .blue)
  plugin.file = project.file
  plugin.root = project.root
  let source = """
    # Привет, мир!
    [Jump](#привет-мир-1)

    <div style="height:600px"></div>

    # Привет, мир!
    [![alt](../test%20badge.svg)](https://example.com)

    ```
    Hello
    ```

    <img src="../test%20badge.svg" onload="document.title='unsafe'">
    """
  let html = MarkdownHTML.render(source)
  try #require(MarkdownBrowser.page(html, plugin).contains("img-src edit-md:;"))
  let host = NSHostingView(rootView: MarkdownBrowser(html: html, plugin: plugin))
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
    styleMask: .titled, backing: .buffered, defer: false)
  window.contentView = host
  window.orderFront(nil)
  defer { window.orderOut(nil) }
  func browser(_ view: NSView) -> WKWebView? {
    if let web = view as? WKWebView { return web }
    for child in view.subviews { if let web = browser(child) { return web } }
    return nil
  }
  for _ in 0..<100 {
    try await Task.sleep(for: .milliseconds(50))
    guard let web = browser(host), web.url != nil, !web.isLoading else { continue }
    let result = try await web.evaluateJavaScript(
      """
      [document.title,document.querySelector('h1:last-of-type')?.id,
       document.querySelector('button')?.textContent,...Array.from(document.images,i=>i.naturalWidth)].join('|')
      """)
    try #require(result as? String == "|привет-мир-1|Copy|32|32")
    _ = try await web.evaluateJavaScript("document.querySelector('a').click()")
    for _ in 0..<30 {
      if try await web.evaluateJavaScript("scrollY > 0") as? Bool == true { return }
      try await Task.sleep(for: .milliseconds(50))
    }
    Issue.record("Did not scroll to the second heading")
    return
  }
  Issue.record("Markdown Preview failed to load")
}
