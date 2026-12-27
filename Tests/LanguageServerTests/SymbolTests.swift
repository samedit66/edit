import Foundation
import Testing

@testable import LanguageServer

@Test func symbolResponses() throws {
  let point = #"{"line":2,"character":4}"#
  let range = #"{"start":\#(point),"end":\#(point)}"#
  let file = URL(fileURLWithPath: "/tmp/ab.ex")
  let tree =
    #"[{"name":"A","kind":2,"range":\#(range),"children":[{"name":"b","kind":12,"range":\#(range),"selectionRange":\#(range)}]}]"#
  let rows = try LSPSymbol.decode(Data(tree.utf8), document: file)
  #expect(rows.map(\.name) == ["A", "b"])
  #expect(rows.last?.depth == 1)
  #expect(rows.last?.container == "A")
  #expect(rows.last?.target?.url == file)
  let flat =
    #"{"name":"f","kind":900,"containerName":"A","tags":[1],"location":{"uri":"file:///tmp/ab.ex","range":\#(range)}}"#
  let symbol = try #require(LSPSymbol.decode(Data("[\(flat)]".utf8)).first)
  #expect(symbol.deprecated && symbol.kind == 900 && symbol.container == "A")
  #expect(try LSPSymbol.decode(Data("[\(flat),\(flat)]".utf8)).count == 1)
  let lazy = #"[{"name":"f","kind":12,"location":{"uri":"file:///tmp/ab.ex"},"data":42}]"#
  let stub = try #require(LSPSymbol.decode(Data(lazy.utf8), resolve: true).first)
  #expect(stub.target == nil && stub.original != nil)
  #expect(try stub.resolved(Data(flat.utf8)).selectionRange.start.character == 4)
  #expect(try LSPSymbol.decode(Data("null".utf8), resolve: true).isEmpty)
  #expect(try LSPSymbol.decode(Data(lazy.utf8)).isEmpty)
}

@Test func symbolOptions() throws {
  let response =
    #"{"capabilities":{"workspaceSymbolProvider":{"resolveProvider":true},"typeDefinitionProvider":{},"referencesProvider":true,"documentHighlightProvider":false}}"#
  let caps = try JSONDecoder().decode(InitializeResult.self, from: Data(response.utf8)).capabilities
  #expect(caps.workspaceSymbolProvider?.resolve == true)
  #expect(caps.typeDefinitionProvider?.enabled == true)
  #expect(caps.referencesProvider?.enabled == true)
  #expect(caps.documentHighlightProvider?.enabled == false)
}
