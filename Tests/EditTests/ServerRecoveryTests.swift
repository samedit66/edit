import AppKit
import Testing

@testable import edit

extension ProjectTests {
  @MainActor private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<300 {
      if condition() { return }
      try await Task.sleep(for: .milliseconds(15))
    }
    try #require(condition())
  }

  @MainActor @Test func serverToolRefresh() async throws {
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let model = try await openNavigationFixture("warning")
    let service = model.languageService
    #expect(service.configuredServer?.id == "nav")
    let previous = try #require(model.toolsCheckedAt)
    model.updateTools()
    #expect(model.checkingTools)
    await model.toolTask?.value
    #expect(!model.checkingTools)
    #expect(try #require(model.toolsCheckedAt) > previous)
    model.toolSettings?["server"] = ""
    model.updateTools()
    await model.toolTask?.value
    #expect(service.configuredServer == nil)
    #expect(service.selected == nil)
    service.close()
    #expect(model.toolsCheckedAt == nil)
    await service.shutdown()
  }

  @MainActor @Test func recoverUnsavedBuffer() async throws {
    defer { cleanup() }
    let model = try await openNavigationFixture("recover")
    let service = model.languageService
    try await waitUntil { !model.editor.diagnostics.isEmpty }
    model.editor.insertText("x", replacementRange: NSRange(location: 9, length: 0))
    try await waitUntil { service.state == .restarting }
    #expect(service.diagnosticStatus?.contains("out of date") == true)
    #expect(model.filteredProblems.first?.item.provisional == true)
    #expect(model.editor.diagnostics.first?.problem.provisional == true)
    model.editor.insertText("y", replacementRange: NSRange(location: 0, length: 0))
    // Hold autosave while the replacement server starts, even on a busy runner.
    model.pauseForReview()
    try await waitUntil {
      service.ready && self.log.contains("yalpha = 2x")
        && model.editor.diagnostics.first?.problem.provisional == false
    }
    #expect(model.dirty)
    #expect(log.components(separatedBy: " initialize ").count == 3)
    #expect(
      log.split(separator: "\n").last(where: { $0.contains("textDocument/didOpen") })?.contains(
        "yalpha = 2x") == true)
    #expect(
      try String(contentsOf: root.appendingPathComponent("test.py"), encoding: .utf8)
        != "yalpha = 2x")
    await service.shutdown()
  }

  private var log: String {
    (try? String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)) ?? ""
  }

  @MainActor @Test func stopRepeatedFailures() async throws {
    defer { cleanup() }
    let model = try await openNavigationFixture("bad")
    let service = model.languageService
    try await waitUntil { service.state == .stopped }
    #expect(log.components(separatedBy: " initialize ").count == 3)
    #expect(service.guidance?.contains("edit and save") == true)
    #expect(service.status == "Needs Attention")
    #expect(service.diagnosticReport.contains("Content-Length"))
    #expect(!service.diagnosticReport.contains("server.py"))
    #expect(!service.diagnosticReport.contains(root.path))
    #expect(!service.diagnosticReport.contains("bad"))
    #expect(service.diagnosticStatus?.contains("unavailable") == true)
    #expect(model.editor.diagnostics.isEmpty)
    await service.shutdown()
  }
}

@Test func boundedServerHistory() {
  var log = ServerHistory()
  for i in 1...40 { log.record("Event #" + String(i)) }
  #expect(log.events.count == 30)
  #expect(log.events.first?.hasSuffix("#11") == true)
}

extension ProjectTests {
  @MainActor @Test func assistancePreferences() async throws {
    defer { cleanup() }
    let model = try await openNavigationFixture("complete")
    let service = model.languageService
    let editor = model.editor
    let controller = editor.completions
    #expect(service.suggestions == .automatic && service.automaticSignatures)
    service.suggestions = .manual
    service.automaticSignatures = false
    editor.setSelectedRange(NSRange(location: 5, length: 0))
    func type(_ ch: String) { editor.insertText(ch, replacementRange: editor.selectedRange()) }
    type("(")
    type(".")
    #expect(!controller.active)
    controller.signature()
    try await waitUntil { controller.signatureHelp != nil }
    controller.dismiss()
    controller.complete()
    try await waitUntil { !controller.rows.isEmpty }
    controller.dismiss()
    service.suggestions = .triggers
    type("a")
    type("l")
    #expect(!controller.active)
    type(".")
    try await waitUntil { !controller.rows.isEmpty }
    await service.shutdown()
  }

  @MainActor @Test func manualWorkspaceDiagnostics() async throws {
    defer { cleanup() }
    let model = try await openNavigationFixture("pull")
    let service = model.languageService
    #expect(service.backgroundChecks)
    service.backgroundChecks = false
    service.save()
    #expect(!service.checkingProject)
    try await waitUntil { !model.editor.diagnostics.isEmpty }
    #expect(!log.contains(" workspace/diagnostic "))
    service.refreshProject()
    try await waitUntil { self.log.contains(" workspace/diagnostic ") }
    service.backgroundChecks = true
    #expect(service.checkingProject)
    await service.shutdown()
  }
}

extension ProjectTests {
  @MainActor @Test(arguments: ["declined", "invalid-hover", "warning", "cancelled-hover"])
  func isolatedServerIssue(_ mode: String) async throws {
    defer { cleanup() }
    let model = try await openNavigationFixture(mode)
    let service = model.languageService
    if mode == "warning" {
      try await waitUntil { service.serverMessage == "private warning" }
      #expect(service.status == "Running")
    } else if mode == "cancelled-hover" {
      await #expect(throws: CancellationError.self) { try await service.hover(at: 1) }
      #expect(service.issue == nil)
      try Task.checkCancellation()
    } else {
      await #expect(throws: (any Error).self) { try await service.hover(at: 1) }
      #expect(service.issue != nil)
    }
    #expect(service.ready)
    #expect(!service.diagnosticReport.contains("private"))
    #expect(try await !service.definition(at: 1).isEmpty)
    #expect(log.components(separatedBy: " initialize ").count == 2)
    await service.shutdown()
  }

  @MainActor @Test(arguments: ["revoke", "close", "disable"])
  func cancelReconnect(_ action: String) async throws {
    defer { cleanup() }
    let model = try await openNavigationFixture("recover")
    let service = model.languageService
    model.editor.insertText("x", replacementRange: NSRange(location: 9, length: 0))
    try await waitUntil { service.state == .restarting }
    switch action {
    case "revoke":
      model.trust.forget(try #require(model.trust.identity?.path))
      #expect(service.state == .restricted)
      #expect(service.configuredServer?.id == "nav")
    case "disable": service.select(nil)
    default: service.close()
    }
    try await Task.sleep(for: .milliseconds(500))
    #expect(!service.ready)
    #expect(log.components(separatedBy: " initialize ").count == 2)
    await service.shutdown()
  }
}
