import Foundation
import MarkdownPlugin
import PluginAPI
import ShellPlugin
import Testing

@testable import edit

@Test func shellTokens() {
  let source = """
    #!/usr/bin/env bash
    export NAME='world #1'
    if test -n "$NAME"; then
      printf '%s' ${NAME} | grep -i world >> out # filter
    fi
    """
  let spans = ShellSyntax().spans(in: source)
  func tokens(_ kind: SyntaxSpan.Kind) -> [String] {
    spans.filter { $0.kind == kind }.map { (source as NSString).substring(with: $0.range) }
  }
  #expect(tokens(.keyword) == ["export", "if", "then", "fi"])
  #expect(tokens(.identifier) == ["test", "printf", "grep"])
  #expect(tokens(.constant) == ["NAME", "${NAME}"])
  #expect(tokens(.comment) == ["#!/usr/bin/env bash", "# filter"])
  #expect(tokens(.string) == ["'world #1'", "\"$NAME\"", "'%s'"])
  #expect(tokens(.marker) == ["-n", ";", "|", "-i", ">>"])
}

@Test(arguments: ["sh", "shell", "bash", "zsh", "shell-script", "shellscript"])
func embeddedShell(label: String) {
  let source = "# 🌊\r\n~~~\(label)\r\necho $HOME # test\r\n~~~"
  let spans = ExtensionRegistry.builtins.highlights(for: source, using: MarkdownSyntax())
  let ids = spans.filter { $0.kind == .identifier || $0.kind == .constant }.map {
    (source as NSString).substring(with: $0.range)
  }
  #expect(ids == ["echo", "$HOME"])
}

@Test(arguments: [
  "console", "shell-session", "shellsession", "terminal", "bash-session", "sh-session",
  "zsh-session",
])
func consoleInput(label: String) {
  let source = """
    # 🌊
    ~~~\(label)
    $ echo "hi"
    output $HOME # text
    user@host:~$ git status
    me@mac ~ % pwd
    % printf \\
    > 'done'
    # whoami
    root
    ~~~
    """
  let spans = ExtensionRegistry.builtins.highlights(for: source, using: MarkdownSyntax())
  func tokens(_ kind: SyntaxSpan.Kind) -> [String] {
    spans.filter { $0.kind == kind }.map { (source as NSString).substring(with: $0.range) }
  }
  #expect(tokens(.identifier) == ["echo", "git", "pwd", "printf", "whoami"])
  #expect(tokens(.string) == ["\"hi\"", "'done'"])
  #expect(tokens(.comment).isEmpty)
  #expect(ExtensionRegistry.builtins.resolve(URL(fileURLWithPath: "/sample.\(label)")) == nil)
}

extension ProjectTests {
  @Test func shellFiles() throws {
    defer { cleanup() }
    for ext in ["sh", "bash", "zsh"] {
      let url = root.appendingPathComponent("script.\(ext)")
      try Data("echo $HOME".utf8).write(to: url)
      var document = try Document(url)
      #expect(document.format?.manifest.id == "shell")
      #expect(document.format?.syntax?.id == "shell.syntax")
      try document.save("echo $PWD")
      #expect(try Document(url).text == "echo $PWD")
    }
  }
}
