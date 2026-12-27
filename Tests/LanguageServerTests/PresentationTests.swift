import Foundation
import Testing

@testable import LanguageServer

@Test func presentationCapabilities() throws {
  let data = Data(
    #"{"capabilities":{"diagnosticProvider":{"identifier":"ty","workspaceDiagnostics":true,"interFileDependencies":true},"semanticTokensProvider":{"legend":{"tokenTypes":["class"],"tokenModifiers":[]},"range":{},"full":{"delta":true}},"inlayHintProvider":{"resolveProvider":true}}}"#
      .utf8)
  let c = try JSONDecoder().decode(InitializeResult.self, from: data).capabilities
  #expect(c.diagnosticProvider?.workspaceDiagnostics == true)
  #expect(c.inlayHintProvider?.resolve == true)
  let tokens = try #require(c.semanticTokensProvider)
  #expect(tokens.full && tokens.range && tokens.delta && tokens.legend.tokenTypes == ["class"])
}
