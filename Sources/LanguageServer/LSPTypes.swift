import Foundation

package struct ServerCapabilities: Sendable {
  package var diagnostic: DiagnosticOptions?
  package var semanticTokens: SemanticOptions?
  package var inlayHints = false
  package var resolveInlayHint = false
  package var formatting = false
  package var rangeFormatting = false
  package var onTypeFormatting = false
  package var codeAction = false
  package var codeActionResolve = false
  package var rename = false
  package var prepareRename = false
  package var references = false
  package var documentHighlight = false
  package var documentSymbol = false
  package var workspaceSymbol = false
  package var typeDefinition = false
  package var workspaceSymbolResolve = false
  package var hover = false
  package var definition = false
  package var implementation = false
  package var completion: CompletionOptions?
  package var signature: CompletionOptions?
  package init() {}
}

struct InitializeResult: Decodable {
  struct Capabilities: Decodable {
    let diagnosticProvider: DiagnosticOptions?
    let semanticTokensProvider: SemanticOptions?
    let inlayHintProvider: ProviderSupport?
    private let completionProvider: CompletionCapability?
    var completion: CompletionOptions? { completionProvider?.options }
    private struct CompletionCapability: Decodable {
      let options: CompletionOptions?
      init(from decoder: Decoder) throws {
        // Some servers advertise completion as a boolean, like other optional capabilities.
        if let enabled = try? decoder.singleValueContainer().decode(Bool.self) {
          options =
            enabled
            ? CompletionOptions(
              triggerCharacters: nil, resolveProvider: nil, retriggerCharacters: nil) : nil
        } else {
          options = try CompletionOptions(from: decoder)
        }
      }
    }
    let signatureHelpProvider: CompletionOptions?
    let documentFormattingProvider: ProviderSupport?
    let documentRangeFormattingProvider: ProviderSupport?
    let documentOnTypeFormattingProvider: ProviderSupport?
    let codeActionProvider: ProviderSupport?
    let renameProvider: ProviderSupport?
    let referencesProvider: ProviderSupport?
    let documentHighlightProvider: ProviderSupport?
    let documentSymbolProvider: ProviderSupport?
    let workspaceSymbolProvider: ProviderSupport?
    let typeDefinitionProvider: ProviderSupport?
    let hoverProvider: ProviderSupport?
    let implementationProvider: ProviderSupport?
    let definitionProvider: ProviderSupport?
    let positionEncoding: String?
    let textDocumentSync: Sync?
  }
  struct ServerInfo: Decodable {
    let name: String
    let version: String?
  }
  let capabilities: Capabilities
  let serverInfo: ServerInfo?
}

struct Sync: Decodable {
  var change = 0
  var openClose = false
  var save = false
  var includeText = false
  init() {}
  enum Keys: CodingKey { case change, openClose, save, includeText }
  init(from decoder: Decoder) throws {
    if let number = try? decoder.singleValueContainer().decode(Int.self) {
      change = number
      openClose = number != 0
      return
    }
    let object = try decoder.container(keyedBy: Keys.self)
    change = try object.decodeIfPresent(Int.self, forKey: .change) ?? 0
    openClose = try object.decodeIfPresent(Bool.self, forKey: .openClose) ?? false
    if let options = try? object.nestedContainer(keyedBy: Keys.self, forKey: .save) {
      save = true
      includeText = try options.decodeIfPresent(Bool.self, forKey: .includeText) ?? false
    } else {
      save = (try? object.decode(Bool.self, forKey: .save)) ?? false
    }
  }
}
