import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

@Test func editorConfigSyntax() throws {
  let registry = ExtensionRegistry.builtins
  let url = URL(fileURLWithPath: "/example/.editorconfig")
  let syntax = try #require(registry.resolve(url)?.syntax)
  #expect(registry.resolve(url.appendingPathExtension("sample")) == nil)
  let source = "# 🌊\n; comment\n[*.{swift,h}]\nindent_size = 3\nroot=true\ncustom=with # literal\n"
  let spans = syntax.spans(in: source)
  for (token, kind) in [
    ("# 🌊", SyntaxSpan.Kind.comment), ("; comment", .comment), ("[*.{swift,h}]", .heading),
    ("indent_size", .identifier), ("3", .number), ("true", .keyword), ("with # literal", .string),
  ] {
    #expect(spans.contains(SyntaxSpan((source as NSString).range(of: token), kind)))
  }
}
