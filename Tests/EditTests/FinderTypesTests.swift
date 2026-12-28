import Foundation
import Testing

@Test func finderDocumentTypes() throws {
  let manager = FileManager.default
  let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  let contents = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? manager.removeItem(at: contents) }
  let plugins = contents.appendingPathComponent("Resources/Plugins")
  try manager.createDirectory(
    at: plugins.deletingLastPathComponent(), withIntermediateDirectories: true)
  try manager.copyItem(at: root.appendingPathComponent("Sources/edit/Plugins"), to: plugins)
  let extra = plugins.appendingPathComponent("Notes")
  try manager.createDirectory(at: extra, withIntermediateDirectories: false)
  let manifest = """
    {"apiVersion":1,"id":"notes","name":"Notes","files":{"extensions":["note","c++"]},"editor":"core.text"}
    """
  try Data(manifest.utf8).write(to: extra.appendingPathComponent("manifest.json"))
  let plist = contents.appendingPathComponent("Info.plist")
  try PropertyListEncoder().encode(["CFBundleName": "edit"]).write(to: plist)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
  process.arguments = [
    root.appendingPathComponent("scripts/finder-types.swift").path, contents.path,
  ]
  try process.run()
  process.waitUntilExit()
  try #require(process.terminationStatus == 0)

  let info = try #require(
    PropertyListSerialization.propertyList(from: Data(contentsOf: plist), format: nil)
      as? [String: Any])
  #expect(info["CFBundleName"] as? String == "edit")
  #expect(info["UTExportedTypeDeclarations"] == nil)
  let documents = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
  #expect(documents.count == 2)
  var roles: [String: String] = [:]
  for document in documents {
    #expect(document["LSHandlerRank"] as? String == "Alternate")
    let role = try #require(document["CFBundleTypeRole"] as? String)
    for type in try #require(document["LSItemContentTypes"] as? [String]) {
      #expect(roles[type] == nil)
      roles[type] = role
    }
  }
  #expect(roles["public.swift-source"] == "Editor")
  #expect(roles["public.svg-image"] == "Editor")
  #expect(roles["public.png"] == "Viewer")
  #expect(roles["public.mpeg-2-transport-stream"] == nil)
  #expect(roles["com.apple.logic.exs"] == nil)
  let imports = try #require(info["UTImportedTypeDeclarations"] as? [[String: Any]])
  var extensions: [String: String] = [:]
  for entry in imports {
    let type = try #require(entry["UTTypeIdentifier"] as? String)
    #expect(type.wholeMatch(of: #/[a-z0-9.-]+/#) != nil)
    let tags = try #require(entry["UTTypeTagSpecification"] as? [String: [String]])
    for ext in try #require(tags["public.filename-extension"]) {
      extensions[ext] = try #require(roles[type])
    }
  }
  for ext in ["note", "c++", "ts", "mts", "exs", "rs", "jsx"] {
    #expect(extensions[ext] == "Editor")
  }
  #expect(extensions["apng"] == "Viewer")
  #expect(extensions["COMMIT_EDITMSG"] == nil)
  #expect(extensions[".editorconfig"] == nil)
}
