import Foundation
import Testing

@testable import edit

@Test func commandLineOptions() throws {
  for flag in ["-n", "--new", "--new-window"] {
    #expect(try CLI([flag, "--", "-file"]).path == "-file")
  }
  #expect(try CLI(["--", "-"]).stdin == false)
  #expect(try CLI(["-"]).stdin)
  #expect(try CLI(["--foreground"]).foreground)
  #expect(try CLI(["--help"]).output == CLI.help)
  let version = try String(contentsOfFile: "VERSION", encoding: .utf8).trimmingCharacters(
    in: .newlines)
  for flag in ["-v", "--version"] {
    #expect(try CLI([flag]).output == "edit \(version)")
  }
  for args in [["--bad"], ["a", "b"], ["-g"], ["+0", "a"], ["+42"], ["-", "a"]] {
    #expect(throws: CLI.UsageError.self) { try CLI(args) }
  }
}

extension ProjectTests {
  @Test func commandLineLaunch() throws {
    defer { cleanup() }
    for flag in ["-g", "--goto"] {
      let target = try CLI([flag, file.path + ":2:3"]).target()
      #expect(target.file == file)
      #expect(target.point == Position(line: 2, column: 3))
    }
    #expect(try CLI(["+2", file.path]).target().point == Position(line: 2, column: 1))
    let cli = try CLI([file.path])
    #expect(try !cli.shouldWait(for: cli.target(), registry: .installed()))
    for flag in ["-w", "--wait"] {
      let wait = try CLI([flag, root.path])
      #expect(try wait.shouldWait(for: wait.target(), registry: .installed()))
    }
    for name in ["git-rebase-todo", "COMMIT_EDITMSG", "MERGE_MSG", "TAG_EDITMSG"] {
      let url = root.appendingPathComponent(name)
      try Data().write(to: url)
      let git = try CLI([url.path])
      #expect(try git.shouldWait(for: git.target(), registry: .installed()))
    }
  }

  @Test @MainActor func waitForExplicitClose() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    var closed = false
    model.waitedFile = file
    model.closeWaitedWindow = { closed = true }
    try model.start(Target(file.path))
    model.saveExplicitly()
    let other = root.appendingPathComponent("other.txt")
    try Data().write(to: other)
    model.open(other)
    model.closeFile()
    #expect(!closed)
    model.open(file)
    model.closeFile()
    #expect(closed)
  }

  @Test @MainActor func createOnSave() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    let url = root.appendingPathComponent("new.txt")
    let target = try CLI([url.path]).target()
    try model.start(target)
    model.checkDisk()
    #expect(model.document?.isNew == true)
    #expect(model.finish())
    #expect(!FileManager.default.fileExists(atPath: url.path))
    model.saveExplicitly()
    #expect(try Data(contentsOf: url).isEmpty)
    #expect(model.document?.isNew == false)
    model.editor.string = "hello"
    model.dirty = true
    model.save()
    #expect(try String(contentsOf: url, encoding: .utf8) == "hello")
    var draft = try Document(new: url, registry: .builtins)
    #expect(throws: CocoaError.self) { try draft.save("overwrite") }
    #expect(try String(contentsOf: url, encoding: .utf8) == "hello")
  }
}

@Test func standardInputFile() throws {
  let pipe = Pipe()
  let bytes = Data("Привет\n".utf8)
  try pipe.fileHandleForWriting.write(contentsOf: bytes)
  try pipe.fileHandleForWriting.close()
  let target = try CLI(["-"]).target(input: pipe.fileHandleForReading)
  let url = try #require(target.file)
  defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
  #expect(try Data(contentsOf: url) == bytes)
  #expect(target.root == url.deletingLastPathComponent())
}
