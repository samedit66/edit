import Combine
import Foundation

enum SearchMode {
  case files, text, documentSymbols, workspaceSymbols, references
  var local: Bool { self == .files || self == .text }
}

enum SearchResult {
  case hit(Hit)
  var group: String? {
    switch self {
    case .hit(let hit): return hit.snippet == nil ? nil : hit.item.path
    }
  }
}

@MainActor final class ProjectSearch: ObservableObject {
  unowned let model: Workspace
  @Published private(set) var mode: SearchMode = .files
  @Published private(set) var query = ""
  @Published var searchCase: SearchCase = .smart {
    didSet { if searchCase != oldValue { refreshFiles() } }
  }
  @Published private(set) var results: [SearchResult] = []
  @Published private(set) var selectedIndex = 0
  @Published private(set) var searching = false
  @Published private(set) var visible = false
  @Published private(set) var message = "No matches"
  private var task: Task<Void, Never>?
  var syncField: (_ focus: Bool) -> Void = { _ in }

  init(_ model: Workspace) { self.model = model }

  func setScope(_ scope: SearchMode) {
    guard mode != scope else { return }
    if !mode.local { clear() }
    mode = scope
    refreshFiles()
  }

  func update(_ text: String) {
    guard text != query else { return }
    query = text
    refreshFiles()
  }

  func refreshFiles() {
    guard mode.local else { return }
    cancel()
    results = []
    selectedIndex = 0
    visible = !query.isEmpty
    guard visible else { return }
    searching = true
    let entries = model.entries
    let active = model.document?.url
    let draft = model.editor.string
    let registry = model.registry
    let content = mode == .text
    task = Task { [weak self, query, searchCase] in
      do { try await Task.sleep(for: .milliseconds(130)) } catch { return }
      let job = Task.detached(priority: .userInitiated) {
        Hit.search(
          entries, query: query, content: content, active: active, draft: draft,
          searchCase: searchCase, registry: registry)
      }
      let hits = await withTaskCancellationHandler {
        await job.value
      } onCancel: {
        job.cancel()
      }
      guard !Task.isCancelled else { return }
      self?.results = hits.map(SearchResult.hit)
      self?.searching = false
    }
  }

  func navigate(by step: Int) {
    guard !results.isEmpty else { return }
    selectedIndex = min(max(selectedIndex + step, 0), results.count - 1)
  }

  func openSelected() { select(selectedIndex) }

  func select(_ index: Int) {
    guard results.indices.contains(index) else { return }
    switch results[index] {
    case .hit(let hit): model.select(hit)
    }
  }

  private func cancel() {
    task?.cancel()
    task = nil
    searching = false
  }
  func hide() {
    cancel()
    visible = false
  }
  func clear() {
    hide()
    if !mode.local { mode = .files }
    query = ""
    selectedIndex = 0
    results = []
    message = "No matches"
    syncField(false)
  }
  func reset() { clear() }
}
