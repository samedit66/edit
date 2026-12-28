import ElixirPlugin
import Foundation
import MarkdownPlugin
import PluginAPI
import Testing

@testable import edit

@Test func elixirTokens() {
  let source = """
    defmodule App.Greeter do
      @doc \"""
      # Example
      \"""
      def greet(name) when is_binary(name) do
        {:ok, "Hello #{name}", count: 42} # done
      end
      defp check?(value), do: value |> String.match?(~r/abc#def/i)
    end
    """
  let spans = ElixirSyntax().spans(in: source)
  func tokens(_ kind: SyntaxSpan.Kind) -> [String] {
    spans.filter { $0.kind == kind }.map { (source as NSString).substring(with: $0.range) }
  }
  #expect(tokens(.comment) == ["# done"])
  #expect(
    tokens(.identifier) == [
      "App.Greeter", "@doc", "String",
    ])
  #expect(tokens(.keyword) == ["defmodule", "do", "def", "when", "do", "end", "defp", "end"])
  #expect(
    tokens(.string) == [
      "\"\"\"\n  # Example\n  \"\"\"", "\"Hello #{name}\"", "~r/abc#def/i",
    ])
  #expect(tokens(.function) == ["greet", "is_binary", "check?", "match?"])
  #expect(tokens(.atom) == [":ok", "count:", "do:"])
  #expect(tokens(.punctuation).contains("|>"))
  #expect(tokens(.number) == ["42"])
}

@Test(arguments: ["elixir", "ex", "exs", "Elixir"])
func embeddedElixir(language: String) {
  let code = "def run(), do: :ok # пример\r\n"
  let fence = language == "exs" ? "~~~" : "```"
  let prefix = "# 🌊\r\n\(fence)\(language)\r\n"
  let source = prefix + code + fence + "\r\n## End"
  let result = ExtensionRegistry.builtins.highlights(for: source, using: MarkdownSyntax())
  let expected = ElixirSyntax().spans(in: code).map { span in
    SyntaxSpan(
      NSRange(location: prefix.utf16.count + span.range.location, length: span.range.length),
      span.kind)
  }
  #expect(result.filter { $0.kind != .marker && $0.kind != .heading } == expected)
  #expect(result.last?.kind == .heading)
}

extension ProjectTests {
  @Test func elixirFiles() throws {
    defer { cleanup() }
    for name in ["greeter.ex", "mix.exs"] {
      let url = root.appendingPathComponent(name)
      try Data("IO.puts(:ok)".utf8).write(to: url)
      var document = try Document(url)
      #expect(document.format?.manifest.name == "Elixir")
      #expect(document.format?.syntax?.id == "elixir.syntax")
      try document.save("IO.puts(:done)")
      #expect(try Document(url).text == "IO.puts(:done)")
    }
  }
}
