import Testing

@testable import edit

@Test func fileIcons() {
  for name in [
    "Dockerfile", "Makefile", ".gitignore", "COMMIT_EDITMSG", "git-rebase-todo", "main.swift",
    "main.exs", "main.py", "index.html", "config.toml", "test.sh", "notes.txt", "main.lisp",
  ] {
    #expect(FileMark.resolve(name) != .document)
  }
  #expect(FileMark.resolve("APP.E") == .eiffel)
  #expect(FileMark.resolve("project.ecf") == .eiffel)
  #expect(FileMark.resolve("src.test.TS") == FileMark.resolve("app.ts"))
  #expect(FileMark.resolve("package.json") != FileMark.resolve("data.json"))
  #expect(FileMark.resolve("unknown.xyz") == .document)
}

@MainActor @Test func bundledFileIcons() throws {
  let font = try #require(FileIcon.font)
  #expect(font.fontName == "seti")
  #expect(FileIcon.eiffel?.isValid == true)
}
