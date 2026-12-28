import Foundation
import PluginAPI
import Testing

@testable import MarkdownPlugin
@testable import edit

struct LanguageSyntaxTests {
  private let registry = ExtensionRegistry.builtins

  @Test func formatsAndCodeFences() throws {
    let formats = [
      "swift": "swift", "eiffel": "e", "xml": "xml ecf plist", "yaml": "yaml yml",
      "javascript": "js mjs cjs jsx", "typescript": "ts mts cts tsx", "css": "css scss sass less",
      "sql": "sql", "diff": "diff patch",
    ]
    for (id, extensions) in formats {
      #expect(registry.embeddedSyntax[id]?.id == id + ".syntax")
      for ext in extensions.split(separator: " ") {
        let url = URL(fileURLWithPath: "/sample.test." + ext.uppercased())
        let format = try #require(registry.resolve(url))
        #expect(format.editable)
        #expect(format.manifest.id == id)
        #expect(format.syntax?.id == id + ".syntax")
        #expect(registry.embeddedSyntax[String(ext)]?.id == format.syntax?.id)
      }
    }
    let svg = try #require(registry.resolve(URL(fileURLWithPath: "/sample.SVG")))
    #expect(svg.manifest.id == "svg")
    #expect(svg.editable)
    #expect(svg.syntax?.id == "xml.syntax")
    #expect(registry.embeddedSyntax["svg"]?.id == "xml.syntax")
    let source = "🌊\r\n```e\r\nrequire ok\r\n```\r\n```patch\r\n+new\r\n```"
    let spans = registry.highlights(for: source, using: MarkdownSyntax())
    for (word, kind) in [("require", SyntaxSpan.Kind.keyword), ("+new", .addition)] {
      #expect(spans.contains(SyntaxSpan((source as NSString).range(of: word), kind)))
    }
  }

  private func tokens(_ label: String, _ source: String, _ kind: SyntaxSpan.Kind) -> [String] {
    guard let syntax = registry.embeddedSyntax[label] else {
      Issue.record("Missing syntax for \(label)")
      return []
    }
    return syntax.spans(in: source).filter { $0.kind == kind }.map {
      (source as NSString).substring(with: $0.range)
    }
  }

  @Test func swiftAndContracts() {
    let swift = ##"@MainActor func f() { let s = #"🌊 " // if"#; return 0xFA } /* else */"##
    #expect(tokens("swift", swift, .keyword) == ["func", "let", "return"])
    #expect(tokens("swift", swift, .comment) == ["/* else */"])
    #expect(tokens("swift", swift, .number) == ["0xFA"])
    #expect(tokens("swift", "let x = \"unfinished\nvar y", .keyword) == ["let", "var"])
    #expect(tokens("swift", "\"\"\"\nif //\n\"\"\"\nlet", .keyword) == ["let"])
    let eiffel =
      "class APP\nRequire ok: True -- end\r\ndo print (\"--\") ensure Result > old n\ninvariant check variant end"
    #expect(
      tokens("e", eiffel, .keyword) == [
        "class", "Require", "do", "ensure", "Result", "old", "invariant", "check",
        "variant", "end",
      ])
    #expect(tokens("e", eiffel, .literal) == ["True"])
    #expect(tokens("e", eiffel, .comment) == ["-- end"])
  }

  @Test func documents() {
    let xml = #"<?xml version="1.0"?><e:target name="🌊"><![CDATA[<fake/>]]></e:target>"#
    #expect(tokens("ecf", xml, .keyword) == ["e:target", "e:target"])
    #expect(tokens("xml", xml, .identifier) == ["name"])
    #expect(tokens("svg", xml, .string) == ["\"🌊\"", "<![CDATA[<fake/>]]>"])
    let yaml = "name: '# test' # ✨\r\nbody: |\r\n  if: true\r\n  # text\r\ncount: -2\r\nok: true"
    #expect(tokens("yml", yaml, .key) == ["name", "body", "count", "ok"])
    #expect(tokens("yaml", yaml, .comment) == ["# ✨"])
    #expect(tokens("yaml", yaml, .number) == ["-2"])
    #expect(tokens("yaml", yaml, .literal) == ["true"])
  }

  @Test func web() {
    let script = "interface User { name: string }\nconst x = <Card label={`// 🌊`} />; // return"
    #expect(tokens("tsx", script, .keyword) == ["interface", "string", "const"])
    #expect(tokens("jsx", script, .keyword) == ["const"])
    #expect(tokens("js", script, .comment) == ["// return"])
    #expect(tokens("tsx", script, .identifier).contains("Card"))
    let css = "$gap: 2rem; .card { color: #abc; margin: -1.5px; content: '/* test */' }"
    #expect(tokens("scss", css, .number) == ["2rem", "#abc", "-1.5px"])
    #expect(tokens("css", css, .keyword) == ["color", "margin", "content"])
    #expect(tokens("css", css, .comment).isEmpty)
  }

  @Test func patchPreview() {
    let html = MarkdownHTML.render("```diff\n-old\n+new\n```") { label, code in
      ExtensionRegistry.builtins.embeddedSyntax[label]?.spans(in: code) ?? []
    }
    #expect(html.contains(#"<span class="deletion">-old</span>"#))
    #expect(html.contains(#"<span class="addition">+new</span>"#))
  }

  @Test func queriesAndPatches() {
    let sql = "Select 'it''s -- ok', \"from\", $$select$$ FROM t where id = 42 -- order"
    #expect(tokens("sql", sql, .keyword) == ["Select", "FROM", "where"])
    #expect(tokens("sql", sql, .string) == ["'it''s -- ok'", "$$select$$"])
    #expect(tokens("sql", sql, .comment) == ["-- order"])
    let patch = "--- a/x\r\n+++ b/x\r\n@@ -1 +1 @@\r\n-old 🌊\r\n+new\r\n unchanged"
    #expect(tokens("patch", patch, .heading) == ["--- a/x", "+++ b/x"])
    #expect(tokens("diff", patch, .deletion) == ["-old 🌊"])
    #expect(tokens("diff", patch, .addition) == ["+new"])
  }
}
