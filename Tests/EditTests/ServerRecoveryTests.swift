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

  private var log: String {
    (try? String(contentsOf: root.appendingPathComponent("events"), encoding: .utf8)) ?? ""
  }
}

@Test func boundedServerHistory() {
  var log = ServerHistory()
  for i in 1...40 { log.record("Event #" + String(i)) }
  #expect(log.events.count == 30)
  #expect(log.events.first?.hasSuffix("#11") == true)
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
}
