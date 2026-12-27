import Foundation
import Testing

@testable import LanguageServer

@Test func workspaceEditShapes() throws {
  let e =
    #"{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":1}},"newText":"ok"}"#
  func parse(_ json: String) throws -> WorkspaceEdit {
    try JSONDecoder().decode(WorkspaceEdit.self, from: Data(json.utf8))
  }
  #expect(
    try parse(#"{"changes":{"file:///tmp/x":[\#(e)]}}"#).files.first?.edits.first?.newText == "ok")
  let item = #"{"textDocument":{"uri":"file:///tmp/x","version":3},"edits":[\#(e)]}"#
  #expect(try parse(#"{"documentChanges":[\#(item)]}"#).files.first?.version == 3)
  #expect(throws: (any Error).self) {
    try parse(#"{"documentChanges":[\#(item),{"kind":"delete","uri":"file:///tmp/x"}]}"#)
  }
  #expect(throws: (any Error).self) { try parse(#"{"changes":{"file://remote/tmp/foo":[]}}"#) }
}
@Test func workspaceAnnotations() throws {
  let payload =
    #"{"changeAnnotations":{"a":{"label":"Public API","needsConfirmation":true}},"documentChanges":[{"textDocument":{"uri":"file:///tmp/x","version":null},"edits":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"x","annotationId":"a"}]}]}"#
  let batch = try JSONDecoder().decode(WorkspaceEdit.self, from: Data(payload.utf8))
  #expect(batch.annotations["a"]?.needsConfirmation == true)
  let missing = payload.replacingOccurrences(
    of: "\"annotationId\":\"a\"", with: "\"annotationId\":\"b\"")
  #expect(throws: (any Error).self) {
    try JSONDecoder().decode(WorkspaceEdit.self, from: Data(missing.utf8))
  }
}
