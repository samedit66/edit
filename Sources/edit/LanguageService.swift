import AppKit
import LanguageServer
import PluginAPI

@MainActor
final class LanguageService {
  @MainActor private final class Session {
    let client = LSPClient()
    var context: ToolContext?
    var detachedPaths: [String] = []
    let provider: LanguageServerProvider
    var state = ServerState.starting
    var retryAfter: ContinuousClock.Instant?
    var serverVersion: String?
    var history = ServerHistory()
    var issue: ServerIssue? {
      didSet { if let issue { history.record(issue.details) } }
    }
    var message: String?
    var ready: Bool { state == .running }
    var projectTask: Task<Void, Never>?
    var projectError: String?
    var projectSequence = 0
    var support = ServerCapabilities()
    init(_ provider: LanguageServerProvider) { self.provider = provider }
  }

  let registry: LanguageServerRegistry
  private let editor: TextEditor
  private var sessions: [String: Session] = [:]
  private var current: Session?
  private var document: (url: URL, language: String, fallback: String?, root: URL)?
  private var version = 0
  private var debounce: Task<Void, Never>?
  private var operations: Task<Void, Never>?
  private var stopping: Task<Void, Never>?
  let updates = DocumentUpdates()
  private var tokenWindow: LSPRange?
  var semanticEnabled: Bool {
    get { semanticEnabled(for: language ?? "") }
    set {
      guard let language else { return }
      setSemantic(newValue, for: language)
    }
  }
  func semanticEnabled(for language: String) -> Bool {
    !registry.preferences.bool(forKey: "hideTokens." + language)
  }
  func setSemantic(_ enabled: Bool, for language: String) {
    registry.preferences.set(!enabled, forKey: "hideTokens." + language)
    if language == self.language {
      updateTokens()
    }
    refresh()
  }
  func enabled(_ setting: HintSetting, for target: String? = nil) -> Bool {
    !registry.preferences.bool(forKey: "hide." + setting.key + "." + (target ?? language ?? ""))
  }
  func setHint(_ setting: HintSetting, enabled: Bool, for target: String? = nil) {
    guard let language = target ?? language else { return }
    registry.preferences.set(!enabled, forKey: "hide." + setting.key + "." + language)
    if language == self.language {
      editor.inlays.clear(editor)
      updateHints()
    }
    refresh()
  }
  func resolveHint(_ hint: InlayHint) async throws -> InlayHint {
    try await query { try await $0.resolveHint(hint, version: $1) }
  }
  private func updateHints(scrolling: Bool = false) {
    guard capabilities.inlayHints else { return }
    updates.schedule(.hints, after: scrolling ? .milliseconds(110) : .milliseconds(330)) {
      [weak self] in
      guard let self, self.enabled(.enabled), !self.editor.hasMarkedText() else { return }
      let editor = self.editor
      let visible = editor.characters(in: editor.visibleRect)
      if scrolling, let cached = editor.inlays.window, visible.location >= cached.location,
        NSMaxRange(visible) <= NSMaxRange(cached)
      {
        return
      }
      let index = self.updates.lines(editor.string)
      let range = index.lines(around: visible, padding: 40)
      guard let window = index.range(range) else { return }
      let hints: [InlayHint]
      do {
        hints = try await self.query { try await $0.hints(range: range, version: $1) }
      } catch {
        // Cancellation means a newer edit or request already owns the display.
        if !Task.isCancelled, editor.inlays.window == nil { editor.inlays.clear(editor) }
        return
      }
      guard !editor.hasMarkedText() else { return }
      if index.lines(around: editor.characters(in: editor.visibleRect), padding: 40) != range {
        self.updateHints()
        return
      }
      let types = self.enabled(.types)
      let params = self.enabled(.parameters)
      editor.inlays.set(
        hints.filter { ($0.kind != 1 || types) && ($0.kind != 2 || params) }, index: index,
        window: window, editor: editor)
    }
  }
  func viewportChanged() {
    if editor.inlays.window != nil { updateHints(scrolling: true) }
    if tokenWindow != nil { updateTokens(scrolling: true) }
  }
  private func updateTokens(scrolling: Bool = false) {
    guard let options = capabilities.semanticTokens else { return }
    updates.schedule(.tokens, after: scrolling ? .milliseconds(90) : .milliseconds(210)) {
      [weak self] in
      guard let self else { return }
      let editor = self.editor
      guard self.semanticEnabled else {
        editor.semanticTokens = []
        editor.renderDiagnostics()
        return
      }
      guard !editor.hasMarkedText() else { return }
      let index = self.updates.lines(editor.string)
      var range: LSPRange?
      if options.range
        && (!options.full || index.count > 3000 || editor.string.utf16.count > 300000)
      {
        let span = editor.characters(in: editor.visibleRect)
        if scrolling, let cached = self.tokenWindow, let r = index.range(cached),
          NSIntersectionRange(r, span) == span
        {
          return
        }
        range = index.lines(around: span, padding: 60)
      } else if !options.full {
        return
      }
      let tokens: [SemanticToken]
      do {
        tokens = try await self.query {
          try await $0.semanticTokens(version: $1, range: range, index: index)
        }
      } catch {
        if !Task.isCancelled && !scrolling {
          editor.semanticTokens = []
          editor.renderDiagnostics()
        }
        return
      }
      guard !editor.hasMarkedText() else { return }
      if let range,
        index.lines(around: editor.characters(in: editor.visibleRect), padding: 60) != range
      {
        self.updateTokens()
        return
      }
      self.tokenWindow = range
      editor.semanticTokens = tokens
      editor.renderDiagnostics()
    }
  }
  var refresh: () -> Void = {}

  init(editor: TextEditor, registry: LanguageServerRegistry) {
    self.editor = editor
    self.registry = registry
  }

  var completion: CompletionOptions? { ready ? current?.support.completion : nil }
  var signature: CompletionOptions? { ready ? current?.support.signature : nil }
  var revision: Int { version }

  func complete(at offset: Int, trigger: String?, incomplete: Bool) async throws -> CompletionList {
    guard let session = current, session.ready else { throw CancellationError() }
    let revision = version
    flush()
    // Reserve this snapshot until the request reaches the writer. Waiting for the
    // response here would block subsequent changes and signature help.
    let previous = operations
    let sent = AsyncStream<Void>.makeStream()
    enqueue { for await _ in sent.stream {} }
    defer { sent.continuation.finish() }
    await previous?.value
    try Task.checkCancellation()
    guard session === current else { throw CancellationError() }
    let result: CompletionList
    do {
      result = try await session.client.completion(
        offset: offset, version: revision, trigger: trigger, incomplete: incomplete,
        onSent: { sent.continuation.finish() })
    } catch {
      if !Task.isCancelled, !(error is CancellationError), session === current, session.ready {
        session.issue = ServerIssue(error)
        refresh()
      }
      throw error
    }
    try Task.checkCancellation()
    // The controller can preview an older list but must refresh before inserting.
    guard session === current else { throw CancellationError() }
    return result
  }

  func resolve(_ item: CompletionItem) async throws -> CompletionItem {
    try await query { try await $0.resolve(item, version: $1) }
  }

  func signature(at offset: Int) async throws -> SignatureHelp? {
    try await query { try await $0.signature(offset: offset, version: $1) }
  }

  func codeActions(_ range: NSRange, only: String? = nil) async throws -> [CodeAction] {
    let diagnostics = editor.diagnostics
    if only != "source.organizeImports",
      diagnostics.contains(where: {
        $0.problem.provisional && range.location <= NSMaxRange($0.range)
          && NSMaxRange(range) >= $0.range.location
      })
    {
      throw RefactorError("Waiting for updated diagnostics")
    }
    return try await query {
      try await $0.codeActions(range: range, diagnostics: diagnostics, only: only, version: $1)
    }.filter { action in
      guard let only else { return true }
      return action.kind == only || action.kind?.hasPrefix(only + ".") == true
    }
  }
  func actionEdit(_ action: CodeAction) async throws -> WorkspaceEdit {
    try await query { try await $0.actionEdit(action, version: $1) }
  }
  func format(_ range: NSRange?, options: FormattingOptions) async throws -> [WorkspaceEdit.Edit]? {
    try await query { try await $0.format(range: range, options: options, version: $1) }
  }

  func prepareRename(at offset: Int) async throws -> String? {
    try await query { try await $0.prepareRename(offset: offset, version: $1) }
  }
  func rename(at offset: Int, to name: String) async throws -> WorkspaceEdit {
    try await query { try await $0.rename(offset: offset, version: $1, name: name) }
  }
  func references(_ session: ReferenceSession) async throws -> [DefinitionTarget] {
    guard selected?.id == session.serverID else { throw CancellationError() }
    let url = session.origin
    let point = session.position
    let include = session.includeDeclaration
    return try await query { client, _ in
      try await client.references(url: url, position: point, includeDeclaration: include)
    }
  }

  func workspaceSymbols(_ term: String) async throws -> [LSPSymbol] {
    try await query { client, _ in try await client.workspaceSymbols(term) }
  }
  func resolveSymbol(_ symbol: LSPSymbol) async throws -> DefinitionTarget {
    try await query { client, _ in try await client.resolveSymbol(symbol) }
  }

  private var symbolCache: [LSPSymbol]?
  func documentSymbols() async throws -> [LSPSymbol] {
    if let symbolCache { return symbolCache }
    let items = try await query { try await $0.documentSymbols(version: $1) }
    // A server can return no symbols while it is still indexing this revision.
    if !items.isEmpty { symbolCache = items }
    return items
  }

  var capabilities: ServerCapabilities {
    ready ? current?.support ?? ServerCapabilities() : ServerCapabilities()
  }
  func highlights(at offset: Int) async throws -> [DocumentHighlight] {
    try await query { try await $0.highlights(offset: offset, version: $1) }
  }
  func typeDefinition(at offset: Int) async throws -> [DefinitionTarget] {
    try await query { try await $0.typeDefinition(offset: offset, version: $1) }
  }

  var canHover: Bool { ready && current?.support.hover == true }
  var canImplement: Bool {
    ready
      && (current?.support.implementation == true
        || (!ToolProfile.builtin(language ?? "").implementationSources.isEmpty && canDefine))
  }
  var canDefine: Bool { ready && current?.support.definition == true }

  // Wait for didOpen/didChange, but never put a round trip on the notification queue.
  private func query<T: Sendable>(
    _ request: (LSPClient, Int) async throws -> T
  ) async throws -> T {
    guard let session = current, session.ready else { throw CancellationError() }
    let revision = version
    flush()
    await operations?.value
    try Task.checkCancellation()
    guard session === current, revision == version else { throw CancellationError() }
    let result: T
    do {
      result = try await request(session.client, revision)
    } catch {
      guard !Task.isCancelled, !(error is CancellationError), session === current, session.ready
      else {
        throw CancellationError()
      }
      let issue = ServerIssue(error)
      session.issue = issue
      refresh()
      if issue.canReconnect || error is DecodingError { throw RefactorError(issue.advice) }
      throw error
    }
    try Task.checkCancellation()
    guard session === current, revision == version else { throw CancellationError() }
    return result
  }

  func hover(at offset: Int) async throws -> HoverResult? {
    try await query { try await $0.hover(offset: offset, version: $1) }
  }

  func definition(at offset: Int) async throws -> [DefinitionTarget] {
    try await query { try await $0.definition(offset: offset, version: $1) }
  }

  func implementation(at offset: Int) async throws -> [DefinitionTarget] {
    let sources = ToolProfile.builtin(language ?? "").implementationSources
    return try await query { client, version in
      let targets = try await client.implementation(offset: offset, version: version)
      guard !sources.isEmpty else { return targets }
      // Servers can return a source definition alongside the type stub.
      func source(_ target: DefinitionTarget) -> Bool {
        target.url.isFileURL && sources.contains(target.url.pathExtension.lowercased())
      }
      let implementations = targets.filter(source)
      guard implementations.isEmpty else { return implementations }
      try Task.checkCancellation()
      return try await client.definition(offset: offset, version: version).filter(source)
    }
  }

  var needsShutdown: Bool { !sessions.isEmpty || stopping != nil }
  var language: String? { document?.language }
  var selected: LanguageServerProvider? { current?.provider }
  var configuredServer: LanguageServerProvider? {
    guard let doc = document else { return nil }
    return registry.selected(
      doc.language, fallback: doc.fallback, override: editor.workspace?.toolSettings?["server"])
  }
  var state: ServerState {
    if let current { return current.state }
    if document != nil, editor.workspace?.toolPermit == nil { return .restricted }
    return .disabled
  }
  var issue: ServerIssue? { current?.issue }
  var guidance: String? {
    switch state {
    case .restricted: return "Trust this project to allow external tools to run."
    case .unavailable:
      return (serverMessage ?? "Server unavailable")
        + ". Check Project Tools or choose another server."
    case .stopped:
      let reason =
        issue?.kind == .operation
        ? "The server couldn’t start. Check its executable and arguments."
        : issue?.advice ?? "Check your server settings."
      return reason + " You can still edit and save."
    case .restarting: return "Restoring language features. You can keep editing."
    default: return nil
    }
  }
  var events: [String] { current?.history.events ?? [] }
  var diagnosticReport: String {
    let builtin = registry.builtins.first { $0 == selected }
    return ([builtin?.name ?? "Custom language server", state.rawValue] + events).joined(
      separator: "\n")
  }
  var serverMessage: String? { current?.message }
  var status: String {
    if ready, let version = current?.serverVersion { return "Running · " + version }
    return state.rawValue
  }
  var ready: Bool { current?.ready == true }
  var processIdentifier: Int32? { get async { await current?.client.processIdentifier } }
  var servers: [LanguageServerProvider] { language.map(registry.servers) ?? [] }

  // Keep document notifications in UI order even when actor scheduling differs.
  private func enqueue(_ action: @escaping @Sendable () async -> Void) {
    operations = Task { [previous = operations] in
      await previous?.value
      await action()
    }
  }

  func bind(url: URL?, format: FileFormat?, root: URL) {
    close()
    editor.workspace?.tools = nil
    guard let url, let manifest = format?.manifest else { return }
    let language = manifest.languageServer?.languageId ?? manifest.id
    document = (url, language, manifest.languageServer?.default, root)
    editor.workspace?.refreshTools()
  }

  func select(_ id: String?) {
    guard let language else { return }
    select(id, for: language)
  }

  func select(_ id: String?, for language: String) {
    registry.select(id, language: language)
    restart(language)
  }

  func restart() {
    guard let language else { return }
    restart(language)
  }

  func restart(_ language: String) {
    editor.workspace?.search.serverChanged(language)
    if let old = sessions.removeValue(forKey: language) { retire([old]) }
    guard language == self.language else {
      refresh()
      return
    }
    current = nil
    clear()
    activate()
  }

  func toolsReady(previous: ToolContext?) {
    guard let workspace = editor.workspace, let tools = workspace.tools, document != nil else {
      return
    }
    if let previous {
      let provider = configuredServer
      let executable = provider?.executable ?? ""
      if !previous.matches(tools, server: executable)
        || current?.provider != provider || current?.state == .unavailable
      {
        restart()
      }
      return
    }
    activate()
  }
  private func activate(replacing previous: Session? = nil) {
    defer { refresh() }
    guard let permit = editor.workspace?.toolPermit,
      let doc = document,
      let provider = configuredServer
    else { return }
    guard let tools = editor.workspace?.tools else { return }
    if let previous {
      guard current === previous, sessions[doc.language] === previous,
        previous.provider == provider,
        previous.context?.matches(tools, server: provider.executable) == true
      else { return }
      sessions.removeValue(forKey: doc.language)
    }
    if let old = sessions[doc.language],
      old.provider != provider || old.context?.matches(tools, server: provider.executable) != true
    {
      sessions.removeValue(forKey: doc.language)
      editor.workspace?.search.serverChanged(doc.language)
      retire([old])
    }
    if let session = sessions[doc.language] {
      current = session
      if session.ready { sendOpen(session) }
      return
    }
    let session = Session(provider)
    sessions[doc.language] = session
    current = session
    session.context = tools
    if let previous {
      session.issue = previous.issue
      session.history = previous.history
      session.state = .restarting
      session.retryAfter = .now.advanced(by: .seconds(60))
    }
    session.history.record(session.state.rawValue)
    func unavailable(_ reason: String) {
      session.state = .unavailable
      session.message = reason
      session.history.record("Server unavailable")
      problems.clear(doc.language)
      clear()
    }
    if let error = tools.environmentError {
      unavailable(error)
      return
    }
    if tools.unavailable.contains(provider.executable) == true {
      unavailable("Missing component · " + provider.executable)
      return
    }
    let builtin = registry.builtins.first {
      $0.languageID == doc.language
        && ($0.id == provider.id
          || ($0.executable == (provider.executable as NSString).lastPathComponent
            && $0.arguments == provider.arguments))
    }
    let configured = builtin != nil
    if configured, let message = tools.blocked {
      unavailable(message)
      return
    }
    guard
      let file = LanguageServerRegistry.executable(
        tools.command(provider.executable), path: tools.environment["PATH"] ?? "")
    else {
      unavailable("edit couldn’t find " + (provider.executable as NSString).lastPathComponent)
      return
    }
    let detached = configured ? tools.detachedFiles : nil
    if detached != nil { session.detachedPaths = [doc.url.path] }
    let client = session.client
    Task { [weak self, weak session, stopping] in
      await stopping?.value
      guard let session, self?.sessions[doc.language] === session else { return }
      do {
        let options =
          try detached?.options(session.detachedPaths)
          ?? builtin.flatMap { tools.serverOptions[$0.id] }
        let version = try await client.start(
          executable: file, arguments: provider.arguments, root: tools.root,
          environment: tools.environment, permit: permit,
          options: options,
          configuration: configured && tools.configuration.isEmpty == false
            ? tools.configuration : nil, configurationSection: detached?.section)
        let support = await client.support
        guard self?.sessions[doc.language] === session else { return }
        session.support = support
        if session.retryAfter != nil { session.retryAfter = .now.advanced(by: .seconds(60)) }
        session.serverVersion = version
        session.state = .running
        session.history.record("Initialization completed")
        if self?.current === session {
          self?.sendOpen(session)
          self?.refresh()
        }
        self?.listen(session)
        self?.requestProject(session)
      } catch {
        self?.failed(session, error)
      }
    }
  }

  let problems = DiagnosticStore()
  private func receive(_ reports: [DiagnosticReport], from session: Session, sequence: Int) {
    guard sessions[session.provider.languageID] === session, session.ready else { return }
    let language = session.provider.languageID
    var redraw = false
    for report in reports {
      if current === session, document?.url.standardizedFileURL == report.url {
        guard report.version.map({ $0 == version }) ?? (debounce == nil) else { continue }
        redraw = true
      }
      problems.accept(report, language: language, sequence: sequence)
      reconcileSelection(report.url, language: language)
    }
    if redraw, let doc = document {
      let lines = updates.lines(editor.string)
      editor.diagnostics = problems.items(doc.url, language: language).compactMap {
        $0.render(lines)
      }
    }
    refresh()
  }
  var diagnosticStatus: String? {
    switch state {
    case .restarting: return "Reconnecting… Previous diagnostics may be out of date."
    case .stopped, .unavailable: return "Diagnostics unavailable. " + (guidance ?? "")
    case .restricted: return guidance
    case .starting: return "Starting language server…"
    default: return nil
    }
  }
  enum Suggestions: String, CaseIterable {
    case automatic = "Automatically"
    case triggers = "On Trigger Characters"
    case manual = "Manually"
  }
  var suggestions: Suggestions {
    get {
      Suggestions(rawValue: registry.preferences.string(forKey: "suggestions") ?? "") ?? .automatic
    }
    set {
      registry.preferences.set(newValue.rawValue, forKey: "suggestions")
      editor.completions.closeList()
      refresh()
    }
  }
  var automaticSignatures: Bool {
    get { !registry.preferences.bool(forKey: "manualSignatures") }
    set {
      registry.preferences.set(!newValue, forKey: "manualSignatures")
      if !newValue { editor.completions.closeSignature() }
      refresh()
    }
  }
  var backgroundChecks: Bool {
    get { !registry.preferences.bool(forKey: "manualProjectDiagnostics") }
    set {
      registry.preferences.set(!newValue, forKey: "manualProjectDiagnostics")
      for session in sessions.values {
        if newValue {
          requestProject(session)
        } else {
          session.projectSequence = problems.next()
          session.projectTask?.cancel()
          session.projectTask = nil
          session.projectError = nil
        }
      }
      refresh()
    }
  }

  var checkingProject: Bool { sessions.values.contains { $0.projectTask != nil } }
  var projectError: String? { sessions.values.compactMap(\.projectError).first }
  var checksWorkspace: Bool {
    backgroundChecks
      && sessions.values.contains {
        $0.ready && $0.support.diagnostic?.workspaceDiagnostics == true
      }
  }
  func refreshProject() {
    refreshDiagnostics()
    for session in sessions.values { requestProject(session, manual: true) }
  }
  private func requestProject(_ session: Session, manual: Bool = false) {
    guard manual || backgroundChecks else { return }
    guard session.ready, session.support.diagnostic?.workspaceDiagnostics == true else { return }
    session.projectTask?.cancel()
    session.projectError = nil
    let language = session.provider.languageID
    let sequence = problems.next()
    session.projectSequence = sequence
    session.projectTask = Task(priority: .utility) { [weak self, weak session] in
      defer {
        if session?.projectSequence == sequence {
          session?.projectTask = nil
          self?.refresh()
        }
      }
      do {
        try await Task.sleep(for: .milliseconds(700))
        guard let self, let session else { return }
        await self.operations?.value
        try Task.checkCancellation()
        let previous = self.problems.entries[language]?.compactMapValues(\.resultID) ?? [:]
        let reports = try await session.client.workspaceDiagnostics(previous: previous) {
          [weak self, weak session] partial in
          Task { @MainActor in
            guard let self, let session, session.projectSequence == sequence else { return }
            self.receive(partial, from: session, sequence: sequence)
          }
        }
        try Task.checkCancellation()
        self.receive(reports, from: session, sequence: sequence)
      } catch {
        if !Task.isCancelled {
          session?.projectError = "Project diagnostics unavailable. Try Refresh Diagnostics."
        }
      }
    }
    refresh()
  }
  func refreshDiagnostics() {
    guard let doc = document, let session = current, capabilities.diagnostic != nil else { return }
    updates.schedule(.diagnostics, after: .milliseconds(280)) { [weak self, weak session] in
      guard let self, let session, self.current === session else { return }
      let sequence = self.problems.next()
      let previous = self.problems.entries[doc.language]?[doc.url.standardizedFileURL]?.resultID
      do {
        let reports = try await self.query {
          try await $0.documentDiagnostics(version: $1, previous: previous)
        }
        self.receive(reports, from: session, sequence: sequence)
      } catch {
        if !Task.isCancelled { self.discardProvisionalDiagnostics() }
      }
    }
  }
  private func listen(_ session: Session) {
    let client = session.client
    Task { [weak self, weak session] in
      for await event in client.events {
        guard let self, let session, self.sessions[session.provider.languageID] === session else {
          return
        }
        switch event {
        case .refresh(let kind):
          if kind == .diagnostics { self.requestProject(session) }
          if self.current === session {
            if kind == .diagnostics { self.refreshDiagnostics() }
            if kind == .hints { self.updateHints() }
            if kind == .tokens { self.updateTokens() }
          }
        case .diagnostics(let report):
          self.receive([report], from: session, sequence: self.problems.next())
        case .message(let text):
          session.message = text
          session.history.record("Server reported a warning or error")
          self.refresh()
        case .failed(let reason):
          self.failed(session, reason)
          await client.stop(graceful: false)
          return
        }
      }
    }
  }

  private func failed(_ session: Session, _ error: Error) {
    guard sessions[session.provider.languageID] === session else { return }
    session.projectTask?.cancel()
    session.projectSequence = problems.next()
    session.projectTask = nil
    session.projectError = nil
    let issue = ServerIssue(error)
    session.issue = issue
    if current === session, issue.canReconnect, session.state != .restarting,
      session.retryAfter.map({ $0 <= .now }) ?? true, let permit = editor.workspace?.toolPermit
    {
      session.state = .restarting
      let stale = editor.diagnostics.map { $0.provisional(at: $0.range, range: $0.problem.range) }
      problems.markStale(session.provider.languageID)
      clear()
      editor.diagnostics = stale
      refresh()
      Task { [weak self, weak session] in
        guard let session else { return }
        await session.client.stop(graceful: false)
        try? await Task.sleep(for: .milliseconds(350))
        guard let self, self.current === session, self.editor.workspace?.toolPermit === permit
        else { return }
        await self.editor.workspace?.toolTask?.value
        guard self.current === session, self.editor.workspace?.toolPermit === permit else { return }
        self.activate(replacing: session)
      }
      return
    }
    problems.clear(session.provider.languageID)
    session.state = .stopped
    session.history.record("Server stopped")
    if current === session {
      clear()
      refresh()
    }
  }

  private func sendOpen(_ session: Session) {
    guard let doc = document else { return }
    if !session.detachedPaths.isEmpty, let detached = session.context?.detachedFiles,
      !session.detachedPaths.contains(doc.url.path)
    {
      session.detachedPaths.append(doc.url.path)
      enqueue { @MainActor [weak self, weak session, paths = session.detachedPaths] in
        guard let self, let session, self.sessions[doc.language] === session else { return }
        do {
          try await session.client.updateConfiguration(
            section: detached.section, options: detached.options(paths), reload: detached.reload)
        } catch {
          // A server without dynamic configuration can still initialize with the active file.
          guard self.sessions[doc.language] === session else { return }
          self.restart(doc.language)
        }
      }
    }
    // bind and restart already advanced the revision. Server startup can overlap a CLI format.
    refreshDiagnostics()
    updateTokens()
    updateHints()
    editor.highlights.update(editor)
    enqueue { [client = session.client, version, text = editor.string] in
      await client.open(
        url: doc.url, language: ToolRoot.documentID(doc.language, file: doc.url), text: text,
        version: version)
    }
  }

  private func discardProvisionalDiagnostics() {
    guard let doc = document, editor.diagnostics.first?.problem.provisional == true else { return }
    problems.invalidate(doc.url, language: doc.language)
    editor.diagnostics = []
    reconcileSelection(doc.url, language: doc.language)
    refresh()
  }

  private func reconcileSelection(_ url: URL, language: String) {
    guard let model = editor.workspace, let selection = model.selectedProblem,
      selection.url == url.standardizedFileURL, selection.language == language,
      !problems.items(url, language: language).contains(where: { $0.id == selection.identity })
    else { return }
    model.selectedProblem = nil
  }

  private func updatePresentation(editing: Bool) {
    let hadTokens = !editor.semanticTokens.isEmpty
    var retained = [Diagnostic]()
    if editing, let edit = editor.pendingEdit, edit.newLength == editor.string.utf16.count,
      !editor.hasMarkedText()
    {
      editor.semanticTokens =
        semanticEnabled
        ? editor.semanticTokens.compactMap { token in
          guard let span = edit.map(token.range) else { return nil }
          var copy = token
          copy.range = span
          return copy
        } : []
      let source = editor.string
      for issue in editor.diagnostics {
        guard let span = edit.map(issue.range) else { continue }
        var range = issue.problem.range
        if issue.range.location >= NSMaxRange(edit.range) {
          let lines = updates.lines(source)
          range = LSPRange(
            start: lines.position(span.location), end: lines.position(NSMaxRange(span)))
        }
        retained.append(issue.provisional(at: span, range: range))
      }
    } else {
      editor.semanticTokens = []
    }
    if editing, let doc = document {
      problems.invalidate(doc.url, language: doc.language, retaining: retained.map(\.problem))
      reconcileSelection(doc.url, language: doc.language)
    }
    if !editor.diagnostics.isEmpty {
      editor.diagnostics = retained
    } else if hadTokens {
      editor.renderDiagnostics()
    }
  }

  private func clear(editing: Bool = false) {
    if !editing { editor.completions.dismiss(reset: true) }
    editor.refactor.cancel()
    updates.cancel()
    editor.inlays.clear(editor)
    tokenWindow = nil
    updatePresentation(editing: editing)
    symbolCache = nil
    editor.workspace?.search.invalidateSymbols()
    editor.highlights.clear(editor)
    editor.cancelNavigation()
    version += 1
    debounce?.cancel()
    debounce = nil
  }

  func update() {
    if state == .restarting {
      clear(editing: true)
      refresh()
      return
    }
    guard ready else { return }
    clear(editing: true)
    refreshDiagnostics()
    updateTokens()
    updateHints()
    editor.highlights.update(editor)
    refresh()
    debounce = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
      self?.flush()
    }
  }

  private func flush() {
    guard let debounce, let client = current?.client else { return }
    debounce.cancel()
    self.debounce = nil
    enqueue { [text = editor.string, version] in await client.change(text: text, version: version) }
  }

  func filesChanged(_ urls: [URL], event: LSPClient.FileEvent = .changed) {
    guard !urls.isEmpty else { return }
    for session in sessions.values where session.ready {
      let files = urls.filter {
        event != .changed || session !== current
          || $0.standardizedFileURL != document?.url.standardizedFileURL
      }
      if !files.isEmpty {
        for url in files { problems.invalidate(url, language: session.provider.languageID) }
        enqueue { [client = session.client] in await client.filesChanged(files, event: event) }
        requestProject(session)
        refresh()
      }
    }
  }

  func save() {
    if let url = document?.url { filesChanged([url]) }
    guard ready, let client = current?.client else { return }
    flush()
    enqueue { await client.save() }
    if let current { requestProject(current) }
    refreshDiagnostics()
  }

  func close() {
    editor.workspace?.toolTask?.cancel()
    editor.workspace?.toolTask = nil
    editor.workspace?.toolSnapshot = nil
    editor.workspace?.toolsCheckedAt = nil
    editor.workspace?.tools = nil
    if let current, current.state == .restarting {
      sessions.removeValue(forKey: current.provider.languageID)
      retire([current])
    }
    discardProvisionalDiagnostics()
    if ready, let client = current?.client { enqueue { await client.close() } }
    clear()
    current = nil
    document = nil
    refresh()
  }

  private func retire(_ old: [Session]) {
    for session in old {
      session.projectTask?.cancel()
      problems.clear(session.provider.languageID)
    }
    let clients = old.map(\.client)
    stopping = Task { [previous = stopping, operations] in
      await previous?.value
      await operations?.value
      await withTaskGroup(of: Void.self) { group in
        for client in clients { group.addTask { await client.stop() } }
      }
    }
  }

  func reset() {
    close()
    if !sessions.isEmpty { retire(Array(sessions.values)) }
    sessions.removeAll()
  }

  func shutdown() async {
    reset()
    await stopping?.value
  }
}
