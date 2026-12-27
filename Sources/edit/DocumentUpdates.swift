import Foundation
import LanguageServer

@MainActor final class DocumentUpdates {
  typealias Feature = LSPClient.Refresh
  private var tasks = [Feature: Task<Void, Never>]()
  private var index: LineIndex?
  func lines(_ source: String) -> LineIndex {
    if let index { return index }
    let value = LineIndex(source)
    index = value
    return value
  }

  func cancel() {
    for task in tasks.values { task.cancel() }
    tasks.removeAll()
    index = nil
  }

  func schedule(
    _ feature: Feature, after delay: Duration, action: @escaping @MainActor () async throws -> Void
  ) {
    tasks[feature]?.cancel()
    tasks[feature] = Task { [weak self] in
      defer { if !Task.isCancelled { self?.tasks[feature] = nil } }
      do {
        try await Task.sleep(for: delay)
        try Task.checkCancellation()
        try await action()
      } catch {
        // Presentation requests are optional. A later update can retry.
      }
    }
  }
}
