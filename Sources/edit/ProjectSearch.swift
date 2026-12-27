import Combine
import Foundation
import LanguageServer

enum SearchMode {
  case files, text, documentSymbols, workspaceSymbols, references
  var local: Bool { self == .files || self == .text }
}

enum SearchResult {
  case hit(Hit)
  case symbol(LSPSymbol)
  var group: String? {
    switch self {
    case .symbol: return nil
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
  private var workspaceCache: [String: [LSPSymbol]] = [:]
  private var task: Task<Void, Never>?
  var syncField: (_ focus: Bool) -> Void = { _ in }

  init(_ model: Workspace) { self.model = model }

  func setScope(_ scope: SearchMode) {
    guard mode != scope else { return }
    if !mode.local { clear() }
    mode = scope
    refreshFiles()
  }

  var term: String {
    if mode == .documentSymbols || mode == .workspaceSymbols { return String(query.dropFirst()) }
    if mode == .files && (query.hasPrefix("\\@") || query.hasPrefix("\\#")) {
      return String(query.dropFirst())
    }
    return query
  }

  func showSymbols(_ marker: String) {
    model.editor.cancelNavigation()
    model.editor.completions.dismiss()
    clear()
    mode = .files
    update(marker)
    syncField(true)
  }

  func invalidateSymbols() {
    if mode == .documentSymbols || mode == .workspaceSymbols { clear() }
  }

  func update(_ text: String) {
    guard text != query else { return }
    query = text
    if mode != .text {
      let next: SearchMode =
        text.first == "@" ? .documentSymbols : text.first == "#" ? .workspaceSymbols : .files
      if next != mode {
        cancel()
        results = []
        message = "No matches"
        workspaceCache.removeAll()
        mode = next
        syncField(false)
      }
    }
    switch mode {
    case .documentSymbols: fileSymbols()
    case .workspaceSymbols: projectSymbols()
    default: refreshFiles()
    }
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
    task = Task { [weak self, query = term, searchCase] in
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

  func path(_ url: URL) -> String {
    let base = model.root.pathComponents
    if url.pathComponents.starts(with: base) {
      return url.pathComponents.dropFirst(base.count).joined(separator: "/")
    }
    return (url.path as NSString).abbreviatingWithTildeInPath
  }

  private func projectSymbols() {
    cancel()
    visible = true
    let service = model.languageService
    guard service.capabilities.workspaceSymbol else {
      message = "Project symbols unavailable"
      return
    }
    let filter = term
    guard !filter.isEmpty else {
      results = []
      message = "Type a symbol name"
      return
    }
    if let cached = workspaceCache[filter] {
      presentProject(cached)
      return
    }
    searching = true
    task = Task { [weak self] in
      do {
        try await Task.sleep(for: .milliseconds(150))
        let items = try await service.workspaceSymbols(filter)
        guard let self, !Task.isCancelled else { return }
        if self.workspaceCache.count >= 8 { self.workspaceCache.removeAll() }
        self.workspaceCache[filter] = items
        self.presentProject(items)
      } catch {
        if !Task.isCancelled {
          self?.searching = false
          self?.results = []
          self?.message = "Project symbols unavailable"
        }
      }
    }
  }

  private func presentProject(_ items: [LSPSymbol]) {
    searching = false
    message = "No matches"
    let current = model.document?.url
    let filter = term
    let ranked = items.enumerated().map { i, item in
      (NameMatch(item.name, filter)?.rank ?? 5, item.url == current ? 0 : 1, i)
    }.sorted(by: <)
    results = ranked.map { SearchResult.symbol(items[$0.2]) }
    selectedIndex = 0
  }

  private func fileSymbols() {
    cancel()
    visible = true
    let service = model.languageService
    guard service.capabilities.documentSymbol else {
      message = "File symbols unavailable"
      return
    }
    searching = true
    task = Task { [weak self] in
      do {
        let items = try await service.documentSymbols()
        guard let self, !Task.isCancelled else { return }
        let filter = self.term
        self.message = "No matches"
        self.searching = false
        self.selectedIndex = 0
        if filter.isEmpty {
          let lines = LineIndex(self.model.editor.string)
          let offset = self.model.editor.selectedRange().location
          self.results = items.map(SearchResult.symbol)
          var shortest = Int.max
          for (i, symbol) in items.enumerated() {
            if let range = symbol.target?.range, let span = lines.range(range, strict: true),
              NSLocationInRange(offset, span), span.length <= shortest
            {
              self.selectedIndex = i
              shortest = span.length
            }
          }
        } else {
          self.results = items.enumerated().compactMap { i, symbol -> (Int, Int)? in
            guard let match = NameMatch(symbol.name, filter) else { return nil }
            return (match.rank, i)
          }.sorted(by: <).map { SearchResult.symbol(items[$0.1]) }
        }
      } catch {
        if !Task.isCancelled {
          self?.searching = false
          self?.message = "File symbols unavailable"
        }
      }
    }
  }

  func navigate(by step: Int) {
    guard !results.isEmpty else { return }
    selectedIndex = min(max(selectedIndex + step, 0), results.count - 1)
  }

  func openSelected() { select(selectedIndex) }

  func select(_ index: Int) {
    guard !searching, results.indices.contains(index) else { return }
    switch results[index] {
    case .hit(let hit): model.select(hit)
    case .symbol(let symbol):
      if let target = symbol.target {
        model.followLocation(target, label: "Symbol")
        return
      }
      let service = model.languageService
      searching = true
      task = Task { [weak self] in
        do {
          let target = try await service.resolveSymbol(symbol)
          guard let self, !Task.isCancelled else { return }
          self.searching = false
          self.model.followLocation(target, label: "Symbol")
        } catch {
          if !Task.isCancelled {
            self?.searching = false
            self?.model.notice("Symbol unavailable")
          }
        }
      }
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
    workspaceCache.removeAll()
    if !mode.local { mode = .files }
    query = ""
    selectedIndex = 0
    results = []
    message = "No matches"
    syncField(false)
  }
  func reset() { clear() }
}
