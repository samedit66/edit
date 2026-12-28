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
  case reference(ReferenceRow)
  var group: String? {
    switch self {
    case .reference(let row): return row.path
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
  private(set) var resultGroups: [Range<Int>] = []
  @Published private(set) var results: [SearchResult] = [] {
    didSet {
      resultGroups.removeAll(keepingCapacity: true)
      var start = results.startIndex
      for i in results.indices.dropFirst() where results[i].group != results[i - 1].group {
        resultGroups.append(start..<i)
        start = i
      }
      if start < results.endIndex { resultGroups.append(start..<results.endIndex) }
    }
  }
  @Published private(set) var selectedIndex = 0
  @Published private(set) var searching = false
  @Published private(set) var visible = false
  @Published private(set) var message = "No matches"
  @Published private(set) var lastReferences: ReferenceSession?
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
    if mode == .references {
      lastReferences?.filter = text
      filterReferences()
      return
    }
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
    let url = url.standardizedFileURL
    let base = model.root.standardizedFileURL.pathComponents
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

  private func updateSymbols(_ symbols: [LSPSymbol]) {
    var next = 0
    if results.indices.contains(selectedIndex), case .symbol(let old) = results[selectedIndex] {
      next =
        symbols.firstIndex {
          $0.url == old.url && $0.name == old.name && $0.container == old.container
            && $0.target?.selectionRange == old.target?.selectionRange
        } ?? 0
    }
    results = symbols.map(SearchResult.symbol)
    selectedIndex = next
  }

  private func presentProject(_ items: [LSPSymbol]) {
    searching = false
    message = "No matches"
    let current = model.document?.url.standardizedFileURL
    let filter = term
    let ranked = items.enumerated().map { i, item in
      (NameMatch(item.name, filter)?.rank ?? 5, item.url.standardizedFileURL == current ? 0 : 1, i)
    }.sorted(by: <)
    updateSymbols(ranked.map { items[$0.2] })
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
        if filter.isEmpty {
          self.selectedIndex = 0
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
          let matches = items.enumerated().compactMap { i, symbol -> (Int, Int)? in
            guard let match = NameMatch(symbol.name, filter) else { return nil }
            return (match.rank, i)
          }.sorted(by: <).map { items[$0.1] }
          self.updateSymbols(matches)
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
    case .reference(let row): visitReference(row.index)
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
  func reset() {
    clear()
    lastReferences?.cancel()
    lastReferences = nil
  }
  func serverChanged(_ language: String) {
    if lastReferences?.language == language { reset() }
  }
  func edited(_ file: URL) {
    invalidateReferences(file)
    if mode == .references { clear() }
  }
  func invalidateReferences(_ file: URL) {
    if let lastReferences {
      let url = file.standardizedFileURL
      if lastReferences.origin.standardizedFileURL == url { lastReferences.originChanged = true }
      if lastReferences.originChanged || lastReferences.urls.contains(url) {
        lastReferences.stale = true
        objectWillChange.send()
      }
    }
  }

  func references(at offset: Int) {
    let editor = model.editor
    let service = model.languageService
    guard service.capabilities.references, let server = service.selected, let file = model.document,
      let range = editor.word(at: offset), !editor.hasMarkedText()
    else {
      model.notice("No symbol here")
      return
    }
    let session = ReferenceSession(
      name: (editor.string as NSString).substring(with: range), origin: file.url,
      position: LineIndex(editor.string).position(offset), language: server.languageID,
      serverID: server.id, includeDeclaration: true)
    session.originHash = editor.string.hashValue
    requestReferences(session)
  }

  func toggleDeclaration() { refreshReferences(toggle: true) }

  func refreshReferences(toggle: Bool = false) {
    guard let old = lastReferences, model.languageService.selected?.id == old.serverID else {
      return
    }
    let current = model.document?.url.standardizedFileURL == old.origin.standardizedFileURL
    let source =
      current ? model.editor.string : (try? Document(old.origin, registry: model.registry))?.text
    guard !old.originChanged, let source, source.hashValue == old.originHash else {
      old.originChanged = true
      old.stale = true
      filterReferences()
      model.notice("Source changed. Run Find All References again.")
      return
    }
    let next = ReferenceSession(
      name: old.name, origin: old.origin, position: old.position,
      language: old.language, serverID: old.serverID,
      includeDeclaration: toggle ? !old.includeDeclaration : old.includeDeclaration)
    next.originHash = old.originHash
    next.filter = query
    if results.indices.contains(selectedIndex), case .reference(let row) = results[selectedIndex] {
      next.pendingSelection = row.target
    }
    requestReferences(next, refreshing: true)
  }

  var referenceCount: String {
    guard let session = lastReferences else { return "" }
    let files = query.isEmpty ? session.files : Set(results.compactMap(\.group)).count
    let count = query.isEmpty ? "" : "\(results.count) of "
    return "\(count)\(session.rows.count) in \(files) \(files == 1 ? "file":"files")"
  }

  private func requestReferences(_ session: ReferenceSession, refreshing: Bool = false) {
    model.editor.cancelNavigation()
    model.editor.completions.dismiss()
    if refreshing {
      // Reconfiguring the toolbar ends field editing and dismisses the results.
      cancel()
      lastReferences?.cancel()
      selectedIndex = 0
      results = []
    } else {
      reset()
    }
    lastReferences = session
    mode = .references
    visible = true
    searching = true
    if !refreshing { syncField(true) }
    let service = model.languageService
    task = Task { [weak self] in
      do {
        let targets = try await service.references(session)
        guard let self, !Task.isCancelled else { return }
        session.load(targets, model: self.model) { [weak self, weak session = session] in
          guard let self, self.mode == .references, self.lastReferences === session else { return }
          self.filterReferences(preserve: true)
        }
        self.searching = false
        self.filterReferences()
      } catch {
        if !Task.isCancelled {
          self?.searching = false
          self?.message = "References unavailable"
        }
      }
    }
  }

  func showLastReferences() {
    guard let session = lastReferences else { return }
    clear()
    mode = .references
    visible = true
    query = session.filter
    filterReferences()
    syncField(true)
  }

  private func filterReferences(preserve: Bool = false) {
    guard let session = lastReferences else { return }
    var old = session.selected
    if let wanted = session.pendingSelection {
      old =
        session.rows.first {
          $0.point == wanted.selectionRange.start
            && $0.target.url.standardizedFileURL == wanted.url.standardizedFileURL
        }?.index
    }
    if preserve, session.pendingSelection == nil, results.indices.contains(selectedIndex),
      case .reference(let row) = results[selectedIndex]
    {
      old = row.index
    }
    results = session.rows.compactMap { row in
      guard
        query.isEmpty || row.path.localizedCaseInsensitiveContains(query)
          || row.preview?.localizedCaseInsensitiveContains(query) == true
      else { return nil }
      return .reference(row)
    }
    selectedIndex =
      old.flatMap { id in
        results.firstIndex {
          if case .reference(let row) = $0 { return row.index == id }
          return false
        }
      } ?? 0
    if let old, results.indices.contains(selectedIndex),
      case .reference(let row) = results[selectedIndex], row.index == old
    {
      session.pendingSelection = nil
    }
    message = query.isEmpty ? "No references" : "No matches"
  }

  func stepReference(_ step: Int) {
    guard let session = lastReferences, !session.rows.isEmpty else { return }
    let count = session.rows.count
    let current = session.selected ?? (step > 0 ? -1 : 0)
    visitReference((current + step + count) % count)
  }

  private func visitReference(_ index: Int) {
    guard let session = lastReferences, session.rows.indices.contains(index) else { return }
    guard !session.stale else {
      model.notice("References changed. Run Find All References again.")
      return
    }
    let row = session.rows[index]
    guard let hash = session.hashes[row.target.url.standardizedFileURL] else {
      model.notice("Reference preview unavailable. Refresh and retry.")
      return
    }
    if model.followLocation(row.target, label: "Reference", expectedHash: hash) {
      session.selected = index
    }
  }
}
