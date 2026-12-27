import AppKit
import Foundation
import GitPlugin
import PluginAPI
import Testing

@testable import edit

extension ProjectTests {
  @Test func gitDocuments() throws {
    defer { cleanup() }
    let git = root.appendingPathComponent(".git")
    try FileManager.default.createDirectory(
      at: git.appendingPathComponent("rebase-merge"), withIntermediateDirectories: true)
    for name in ["rebase-merge/git-rebase-todo", "COMMIT_EDITMSG", "MERGE_MSG", "TAG_EDITMSG"] {
      let url = git.appendingPathComponent(name)
      try Data().write(to: url)
      let target = try Target(url.path)
      var document = try Document(#require(target.file))
      let todo = name.hasSuffix("git-rebase-todo")
      #expect(document.format?.syntax?.id == (todo ? "git.rebase" : "git.message"))
      let value = todo ? "pick abc1234 Пример\n" : "Пример 🌊\n"
      try document.save(value)
      #expect(try Document(url).text == value)
    }
    for name in ["commit_editmsg", "git-rebase-todo.backup", "HEAD", "example.git"] {
      #expect(ExtensionRegistry.builtins.resolve(git.appendingPathComponent(name)) == nil)
    }
  }
}

@Test func rebaseHighlighting() {
  let source = "# 🌊\r\npick abc1234 Тема #42\nf -C 1234abcd fix\nexec echo #text\nbreak\n"
  let spans = GitRebaseSyntax().spans(in: source)
  #expect(
    spans.map(\.kind) == [
      .comment, .keyword, .number, .keyword, .marker, .number, .keyword, .keyword,
    ])
  #expect(
    spans.map { (source as NSString).substring(with: $0.range) } == [
      "# 🌊", "pick", "abc1234", "f", "-C", "1234abcd", "exec", "break",
    ])
}

@Test func messageHighlighting() {
  let source = "\n# comment\npick abc1234 🌊\n\nBody\nSigned-off-by: Author\n"
  let spans = GitMessageSyntax().spans(in: source)
  #expect(spans.map(\.kind) == [.comment, .heading, .keyword])
  #expect(
    spans.map { (source as NSString).substring(with: $0.range) } == [
      "# comment", "pick abc1234 🌊", "Signed-off-by:",
    ])
}

extension ProjectTests {
  @Test @MainActor func cancelGitEdit() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    let url = root.appendingPathComponent("git-rebase-todo")
    let original = "pick abc1234 тема\r\n"
    try Data(original.utf8).write(to: url)
    #expect(try model.launch(Target(url.path)))
    model.editor.string = "drop abc1234 тема\n"
    model.dirty = true
    model.save()
    #expect(try Document(url).text == model.editor.string)
    model.editor.string = "unsaved"
    model.dirty = true
    #expect(model.cancelSession() == 1)
    #expect(try Data(contentsOf: url) == Data(original.utf8))
  }

  @Test @MainActor func cancelGitAfterSwitchingFiles() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    let url = root.appendingPathComponent("COMMIT_EDITMSG")
    try Data().write(to: url)
    #expect(try model.launch(Target(url.path)))
    model.editor.string = "draft"
    model.dirty = true
    model.open(file)
    model.editor.string = "keep this"
    model.dirty = true
    #expect(model.cancelSession() == 1)
    #expect(try Document(url).text.isEmpty)
    #expect(try Document(file).text == "keep this")
  }

  @Test @MainActor func cancelGitPreservesExternalWrites() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    let url = root.appendingPathComponent("MERGE_MSG")
    try Data().write(to: url)
    #expect(try model.launch(Target(url.path)))
    model.editor.string = "draft"
    model.dirty = true
    model.save()
    try Data("external".utf8).write(to: url)
    #expect(model.cancelSession() == 1)
    #expect(try Document(url).text == "external")
  }

  @Test @MainActor func normalLaunchHasNoGitCancellation() throws {
    defer { cleanup() }
    let model = Workspace(root: root)
    #expect(try !model.launch(Target(file.path)))
    model.selectLanguage(model.registry.resolve(root.appendingPathComponent("COMMIT_EDITMSG")))
    #expect(model.language?.manifest.id == "git")
    #expect(model.launchSession == nil)
    model.resetLanguage()
    let url = root.appendingPathComponent("TAG_EDITMSG")
    try Data().write(to: url)
    model.open(url)
    #expect(model.cancelSession() == nil)
  }
}

@Test func gitCancelExitStatus() async {
  await #expect(processExitsWith: .exitCode(1)) {
    try await MainActor.run {
      _ = NSApplication.shared
      let project = try ProjectTests()
      let url = project.root.appendingPathComponent("TAG_EDITMSG")
      try Data().write(to: url)
      let delegate = Delegate()
      _ = try delegate.model.launch(Target(url.path))
      project.cleanup()
      delegate.cancelSession()
    }
  }
}

extension ProjectTests {
  @Test @MainActor func launchActionsFollowOriginalFile() throws {
    defer { cleanup() }
    let url = root.appendingPathComponent("git-rebase-todo")
    try Data("pick abc1234 original".utf8).write(to: url)
    let model = Workspace(root: root)
    #expect(try model.launch(Target(url.path)))
    #expect(model.launchSession?.configuration.actions == [.cancel, .saveAndClose])
    model.selectLanguage(nil)
    #expect(model.atLaunchFile)
    model.open(file)
    model.editor.string = "other"
    model.dirty = true
    #expect(!model.atLaunchFile)
    #expect(!model.finishLaunch())
    #expect(try Document(file).text == "other")
    #expect(model.activeURL == url)
    #expect(model.atLaunchFile)
    model.editor.string = "reword abc1234 original"
    model.dirty = true
    #expect(model.finishLaunch())
    #expect(try Document(url).text == "reword abc1234 original")
  }

  @Test @MainActor func launchConflictPreventsSuccess() throws {
    defer { cleanup() }
    let url = root.appendingPathComponent("COMMIT_EDITMSG")
    try Data().write(to: url)
    let model = Workspace(root: root)
    #expect(try model.launch(Target(url.path)))
    model.editor.string = "local"
    model.dirty = true
    try Data("remote".utf8).write(to: url)
    #expect(!model.finishLaunch())
    #expect(model.warning != nil)
    #expect(!model.finishLaunch())
    #expect(model.editor.string == "local")
    #expect(try Document(url).text == "remote")
  }
}
