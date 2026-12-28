import Foundation

public actor LSPClient {
  public enum Refresh: String, Sendable, CaseIterable {
    case diagnostics = "workspace/diagnostic/refresh"
    case tokens = "workspace/semanticTokens/refresh"
    case hints = "workspace/inlayHint/refresh"
  }
  public enum Event: Sendable {
    case refresh(Refresh)
    case diagnostics(DiagnosticReport)
    case failed(LSPError)
    case message(String)
  }
  public nonisolated let events: AsyncStream<Event>
  private let sink: AsyncStream<Event>.Continuation
  var diagnosticProgress = [String: @Sendable ([DiagnosticReport]) -> Void]()
  private var configuration: [String: Any]?
  private var configurationRead: (section: String, reply: AsyncStream<Void>.Continuation)?
  package var processIdentifier: Int32? { transport?.process.processIdentifier }
  private var scope: URL?
  private var transport: LSPTransport?
  private var nextID = 0
  private var pending: [Int: CheckedContinuation<Data, Error>] = [:]
  private var sync = Sync()
  private(set) var document: (uri: String, version: Int, text: String)?
  private var stopping = false
  private var initialized = false
  package private(set) var support = ServerCapabilities()
  var fullTokens: SemanticTokens?
  private var lines: LineIndex?
  private var stopWaiters: [CheckedContinuation<Void, Never>] = []
  private var reader: Task<Void, Never>?

  deinit {
    sink.finish()
    if let transport { Task { await transport.stop() } }
  }

  public init() { (events, sink) = AsyncStream.makeStream() }

  public func start(
    executable: URL, arguments: [String], root: URL, environment: [String: String]? = nil,
    permit: ProcessPermit? = nil, options: Data? = nil, configuration: [String: String]? = nil,
    configurationSection: String? = nil,
    timeout: Duration = .seconds(10)
  ) async throws -> String? {
    guard transport == nil, !stopping else { throw LSPError("Client already used") }
    let connection = try LSPTransport(
      executable: executable, arguments: arguments, root: root, environment: environment,
      permit: permit)
    self.configuration = configuration
    scope = root
    transport = connection
    reader = Task { [weak self] in
      do {
        for try await data in connection.messages { try await self?.receive(data) }
      } catch { await self?.fail(error) }
    }
    var params: [String: Any] = [
      "processId": ProcessInfo.processInfo.processIdentifier, "clientInfo": ["name": "edit"],
      "rootUri": root.absoluteString,
      "workspaceFolders": [["uri": root.absoluteString, "name": root.lastPathComponent]],
      "capabilities": [
        "general": ["positionEncodings": ["utf-16"]],
        "workspace": [
          "configuration": configuration != nil || configurationSection != nil,
          "diagnostics": ["refreshSupport": true],
          "semanticTokens": ["refreshSupport": true],
          "inlayHint": ["refreshSupport": true],
          "workspaceEdit": [
            "documentChanges": true, "changeAnnotationSupport": ["groupsOnLabel": true],
          ],
          "symbol": [
            "symbolKind": ["valueSet": Array(1...26)], "tagSupport": ["valueSet": [1]],
            "resolveSupport": ["properties": ["location.range"]],
          ],
        ],
        "textDocument": [
          "inlayHint": [
            "resolveSupport": [
              "properties": ["tooltip", "textEdits", "label.tooltip", "label.location"]
            ]
          ],
          "semanticTokens": Self.semanticCapabilities,
          "formatting": [:], "rangeFormatting": [:],
          "codeAction": [
            "codeActionLiteralSupport": [
              "codeActionKind": [
                "valueSet": [
                  "", "quickfix", "refactor", "refactor.extract", "refactor.inline",
                  "refactor.rewrite", "source", "source.organizeImports",
                ]
              ]
            ], "disabledSupport": true, "isPreferredSupport": true, "dataSupport": true,
            "resolveSupport": ["properties": ["edit"]], "honorsChangeAnnotations": true,
          ],
          "rename": [
            "prepareSupport": true, "prepareSupportDefaultBehavior": 1,
            "honorsChangeAnnotations": true,
          ],
          "documentSymbol": [
            "hierarchicalDocumentSymbolSupport": true, "symbolKind": ["valueSet": Array(1...26)],
            "tagSupport": ["valueSet": [1]],
          ],
          "references": [:], "documentHighlight": [:], "typeDefinition": ["linkSupport": true],
          "completion": [
            "contextSupport": true,
            "completionItem": [
              "snippetSupport": true, "documentationFormat": ["markdown", "plaintext"],
              "insertReplaceSupport": true, "labelDetailsSupport": true,
              "resolveSupport": ["properties": ["documentation", "detail", "additionalTextEdits"]],
            ],
          ],
          "signatureHelp": [
            "signatureInformation": [
              "documentationFormat": ["markdown", "plaintext"],
              "activeParameterSupport": true, "parameterInformation": ["labelOffsetSupport": true],
            ]
          ],
          "hover": ["contentFormat": ["markdown", "plaintext"]],
          "implementation": ["linkSupport": true],
          "definition": ["linkSupport": true],
          "diagnostic": ["relatedDocumentSupport": true],
          "publishDiagnostics": [
            "tagSupport": ["valueSet": [1, 2]], "relatedInformation": true, "versionSupport": true,
            "dataSupport": true,
          ],
          "synchronization": ["didSave": true],
        ],
      ],
    ]
    if let options {
      let value = try JSONSerialization.jsonObject(with: options)
      params["initializationOptions"] = value
      if let configurationSection {
        self.configuration = [configurationSection: value]
      }
    }
    do {
      let result = try await request("initialize", params, timeout)
      let info = try JSONDecoder().decode(InitializeResult.self, from: result)
      guard (info.capabilities.positionEncoding ?? "utf-16") == "utf-16" else {
        throw LSPError("Server requires a different position encoding", kind: .incompatible)
      }
      guard !stopping else { throw CancellationError() }
      support.diagnostic = info.capabilities.diagnosticProvider
      support.semanticTokens = info.capabilities.semanticTokensProvider
      support.inlayHints = info.capabilities.inlayHintProvider?.enabled == true
      support.resolveInlayHint = info.capabilities.inlayHintProvider?.resolve == true
      support.completion = info.capabilities.completion
      support.signature = info.capabilities.signatureHelpProvider
      support.formatting = info.capabilities.documentFormattingProvider?.enabled == true
      support.rangeFormatting = info.capabilities.documentRangeFormattingProvider?.enabled == true
      support.onTypeFormatting = info.capabilities.documentOnTypeFormattingProvider?.enabled == true
      support.codeAction = info.capabilities.codeActionProvider?.enabled == true
      support.codeActionResolve = info.capabilities.codeActionProvider?.resolve == true
      support.rename = info.capabilities.renameProvider?.enabled == true
      support.prepareRename = info.capabilities.renameProvider?.prepare == true
      support.references = info.capabilities.referencesProvider?.enabled == true
      support.documentHighlight = info.capabilities.documentHighlightProvider?.enabled == true
      support.documentSymbol = info.capabilities.documentSymbolProvider?.enabled == true
      support.workspaceSymbol = info.capabilities.workspaceSymbolProvider?.enabled == true
      support.typeDefinition = info.capabilities.typeDefinitionProvider?.enabled == true
      support.workspaceSymbolResolve = info.capabilities.workspaceSymbolProvider?.resolve == true
      support.hover = info.capabilities.hoverProvider?.enabled == true
      support.implementation = info.capabilities.implementationProvider?.enabled == true
      support.definition = info.capabilities.definitionProvider?.enabled == true
      initialized = true
      sync = info.capabilities.textDocumentSync ?? Sync()
      notify("initialized", [:])
      return info.serverInfo?.version
    } catch {
      await stop(graceful: false)
      throw error
    }
  }

  private func write(_ message: [String: Any]) {
    do { transport?.write(try JSONSerialization.data(withJSONObject: message)) } catch {
      fail(error)
    }
  }
  private func notify(_ method: String, _ params: [String: Any]) {
    write(["jsonrpc": "2.0", "method": method, "params": params])
  }

  package func updateConfiguration(section: String, options: Data, reload: String) async throws {
    guard initialized, !stopping, configurationRead == nil, configuration?[section] != nil
    else { throw CancellationError() }
    configuration?[section] = try JSONSerialization.jsonObject(with: options)
    // The server pulls settings. Queue the reload only after writing its configuration response.
    let (reads, reply) = AsyncStream<Void>.makeStream()
    configurationRead = (section, reply)
    let timer = Task {
      try await Task.sleep(for: .seconds(3))
      reply.finish()
    }
    defer {
      timer.cancel()
      configurationRead = nil
    }
    notify("workspace/didChangeConfiguration", ["settings": [:]])
    var iterator = reads.makeAsyncIterator()
    guard await iterator.next() != nil else {
      throw LSPError("Server did not request updated settings", kind: .timeout)
    }
    guard !stopping else { throw CancellationError() }
    _ = try await request(reload, nil, .seconds(5))
  }
  func request(
    _ method: String, _ params: [String: Any]?, _ timeout: Duration,
    onSent: @Sendable () -> Void = {}
  ) async throws -> Data {
    nextID += 1
    let id = nextID
    let timer = Task {
      try await Task.sleep(for: timeout)
      cancel(id, error: LSPError("\(method) timed out", kind: .timeout))
    }
    defer { timer.cancel() }
    return try await withTaskCancellationHandler {
      try Task.checkCancellation()
      return try await withCheckedThrowingContinuation { continuation in
        pending[id] = continuation
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        message["params"] = params
        write(message)
        onSent()
      }
    } onCancel: {
      Task { await self.cancel(id, error: CancellationError()) }
    }
  }

  private func cancel(_ id: Int, error: Error) {
    guard let reply = pending.removeValue(forKey: id) else { return }
    if initialized { notify("$/cancelRequest", ["id": id]) }
    reply.resume(throwing: error)
  }

  private func index(for text: String) -> LineIndex {
    if let lines { return lines }
    let index = LineIndex(text)
    lines = index
    return index
  }

  func query(
    _ method: String, offset: Int? = nil, version: Int, timeout: Duration,
    context: [String: Any]? = nil, extra: [String: Any] = [:], onSent: @Sendable () -> Void = {}
  ) async throws
    -> Data
  {
    guard !stopping, let doc = document, doc.version == version else { throw CancellationError() }
    var params: [String: Any] = ["textDocument": ["uri": doc.uri]]
    if let offset {
      guard offset >= 0, offset <= doc.text.utf16.count else { throw CancellationError() }
      let point = index(for: doc.text).position(offset)
      params["position"] = ["line": point.line, "character": point.character]
    }
    params["context"] = context
    for (key, value) in extra { params[key] = value }
    let data = try await request(method, params, timeout, onSent: onSent)
    try Task.checkCancellation()
    // Only completion can use a late result as a filtered, non-committable preview.
    guard document?.uri == doc.uri, !stopping,
      document?.version == version || method == "textDocument/completion"
    else {
      throw CancellationError()
    }
    return data
  }

  package func hover(offset: Int, version: Int) async throws -> HoverResult? {
    guard support.hover else { return nil }
    let data = try await query(
      "textDocument/hover", offset: offset, version: version, timeout: .seconds(3))
    guard let result = try JSONDecoder().decode(HoverResponse?.self, from: data) else { return nil }
    return HoverResult(
      contents: result.contents, range: result.range.flatMap { lines?.range($0, strict: true) })
  }

  package func definition(offset: Int, version: Int) async throws -> [DefinitionTarget] {
    guard support.definition else { return [] }
    let data = try await query(
      "textDocument/definition", offset: offset, version: version, timeout: .seconds(5))
    return try DefinitionTarget.decode(data)
  }

  package func implementation(offset: Int, version: Int) async throws -> [DefinitionTarget] {
    guard support.implementation else { return [] }
    let data = try await query(
      "textDocument/implementation", offset: offset, version: version, timeout: .seconds(5))
    return try DefinitionTarget.decode(data)
  }

  private func receive(_ data: Data) throws {
    guard let packet = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      packet["jsonrpc"] as? String == "2.0"
    else { throw LSPError("Invalid JSON-RPC response (\(data.count) bytes)", kind: .invalidJSON) }
    if let method = packet["method"] as? String {
      if let id = packet["id"] {
        if method == "workspace/configuration", let configuration,
          let params = packet["params"] as? [String: Any],
          let items = params["items"] as? [[String: Any]]
        {
          var requestedUpdate = false
          let values: [Any] = items.map { item -> Any in
            if let uri = item["scopeUri"] as? String {
              guard let url = URL(string: uri), url.isFileURL, let scope,
                url.standardizedFileURL.pathComponents.starts(
                  with: scope.standardizedFileURL.pathComponents)
              else { return NSNull() }
            }
            guard let key = item["section"] as? String, let value = configuration[key] else {
              return NSNull()
            }
            if key == configurationRead?.section { requestedUpdate = true }
            return value
          }
          write(["jsonrpc": "2.0", "id": id, "result": values])
          if requestedUpdate { configurationRead?.reply.yield() }
          return
        }
        if let kind = Refresh(rawValue: method) {
          write(["jsonrpc": "2.0", "id": id, "result": NSNull()])
          sink.yield(.refresh(kind))
          return
        }
        write([
          "jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"],
        ])
      } else if method == "window/showMessage", let params = packet["params"] as? [String: Any],
        let message = params["message"] as? String, (params["type"] as? Int ?? 4) <= 2
      {
        sink.yield(.message(String(message.prefix(512))))
      } else if method == "$/progress", let params = packet["params"] as? [String: Any],
        let token = params["token"] as? String, let handler = diagnosticProgress[token],
        let value = params["value"] as? [String: Any]
      {
        handler(Self.reports(value))
      } else if method == "textDocument/publishDiagnostics",
        let params = packet["params"] as? [String: Any], let report = DiagnosticReport(params)
      {
        sink.yield(.diagnostics(report))
      }
    } else if let id = packet["id"] as? Int, let reply = pending.removeValue(forKey: id) {
      if let result = packet["result"] {
        reply.resume(
          with: Result {
            try JSONSerialization.data(withJSONObject: result, options: .fragmentsAllowed)
          })
      } else {
        let error = packet["error"] as? [String: Any]
        if let code = error?["code"] as? Int, [-32800, -32801, -32802].contains(code) {
          reply.resume(throwing: CancellationError())
        } else {
          reply.resume(throwing: LSPError("The server couldn't complete this request."))
        }
      }
    }
  }

  private func fail(_ error: Error) {
    configurationRead?.reply.finish()
    for reply in pending.values { reply.resume(throwing: error) }
    pending.removeAll()
    if !stopping {
      sink.yield(.failed(error as? LSPError ?? LSPError("Connection lost", kind: .connection)))
    }
  }

  public func open(url: URL, language: String, text: String, version: Int) {
    close()
    document = (url.absoluteString, version, text)
    if sync.openClose {
      notify(
        "textDocument/didOpen",
        [
          "textDocument": [
            "uri": url.absoluteString, "languageId": language, "version": version, "text": text,
          ]
        ])
    }
  }

  public func change(text: String, version: Int) {
    guard let doc = document, doc.version != version else { return }
    lines = nil
    document = (doc.uri, version, text)
    guard sync.change != 0 else { return }
    let delta =
      sync.change == 2
      ? ContentChange.incremental(from: doc.text, to: text) : ContentChange(range: nil, text: text)
    do {
      let changes = try JSONSerialization.jsonObject(with: JSONEncoder().encode([delta]))
      notify(
        "textDocument/didChange",
        ["textDocument": ["uri": doc.uri, "version": version], "contentChanges": changes])
    } catch { fail(error) }
  }

  package enum FileEvent: Int, Sendable {
    case created = 1
    case changed, deleted
  }

  package func filesChanged(_ urls: [URL], event: FileEvent) {
    guard initialized, !stopping else { return }
    let events: [[String: Any]] = urls.map { ["uri": $0.absoluteString, "type": event.rawValue] }
    notify("workspace/didChangeWatchedFiles", ["changes": events])
  }

  public func save() {
    guard sync.save, let doc = document else { return }
    var params: [String: Any] = ["textDocument": ["uri": doc.uri]]
    if sync.includeText { params["text"] = doc.text }
    notify("textDocument/didSave", params)
  }

  public func close() {
    fullTokens = nil
    if sync.openClose, let doc = document {
      notify("textDocument/didClose", ["textDocument": ["uri": doc.uri]])
    }
    lines = nil
    document = nil
  }

  public func stop(graceful: Bool = true) async {
    if stopping {
      if transport != nil { await withCheckedContinuation { stopWaiters.append($0) } }
      return
    }
    guard let connection = transport else {
      stopping = true
      sink.finish()
      return
    }
    stopping = true
    close()
    fail(LSPError("Server stopped"))
    if graceful && initialized {
      _ = try? await request("shutdown", nil, .milliseconds(750))
      write(["jsonrpc": "2.0", "method": "exit"])
    }
    await connection.stop()
    reader?.cancel()
    transport = nil
    sink.finish()
    for waiter in stopWaiters { waiter.resume() }
    stopWaiters.removeAll()
  }
}
