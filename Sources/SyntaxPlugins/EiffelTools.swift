import Foundation
import PluginAPI

let eiffelTools = ToolProfile(
  "eiffel", suffixes: ["ecf"], hints: ["build.eant"],
  server: .init(
    id: "eiffel.gelsp", name: "Gobo Eiffel Language Server", languageID: "eiffel",
    executable: "gelsp", arguments: ["--stdio"]),
  configure: { context in
    context.versionArguments = ["gelsp": ["--version"], "gec": ["--version"]]
    let bins = context.installs("github-gobo-eiffel-gobo")
    let paths = context.installed("gelsp", bins: bins)
    context.use("gelsp", candidates: paths)
    if let path = context.paths["gelsp"],
      bins.contains((path as NSString).deletingLastPathComponent)
    {
      context.environment["GOBO"] =
        URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().path
    }
    if let gobo = context.environment["GOBO"] { context.prioritize([gobo + "/bin"]) }
    if let ise = context.environment["ISE_EIFFEL"],
      let platform = context.environment["ISE_PLATFORM"]
    {
      context.prioritize([ise + "/studio/spec/" + platform + "/bin"])
    }
    for name in ["gec", "geant", "gelint", "ec", "estudio"] {
      context.discover(name, pin: context.pins[name])
    }
    let files = ((try? FileManager.default.contentsOfDirectory(atPath: context.root.path)) ?? [])
      .filter { $0.lowercased().hasSuffix(".ecf") }.sorted().map {
        context.root.appendingPathComponent($0)
      }.filter { $0.isInside(context.root) }.map(\.path)
    context.fileChoice("ECF", candidates: files, automatic: files.count == 1)
    let key = "gobo-eiffel.workspaceEcfFile"
    context.configuration[key] = ""
    guard let path = context.paths["ECF"] else {
      if files.count > 1 {
        context.blocked = "Choose an ECF file"
      } else {
        context.notes.append("No ECF · limited analysis")
      }
      return
    }
    let url = URL(fileURLWithPath: path)
    guard let source = url.deletingLastPathComponent().smallText(url.lastPathComponent),
      !source.contains("<!DOCTYPE"), !source.contains("<!ENTITY")
    else {
      context.blocked = "Cannot read ECF"
      return
    }
    let parser = XMLParser(data: Data(source.utf8))
    let targets = Targets()
    parser.delegate = targets
    parser.shouldResolveExternalEntities = false
    guard parser.parse() else {
      context.blocked = "Invalid ECF"
      return
    }
    context.configuration[key] = path
    context.values["Target"] = targets.names
    if let name = context.settings["Target"] {
      guard targets.names.contains(name) else {
        context.blocked = "Choose a valid target"
        return
      }
      context.configuration["gobo-eiffel.workspaceEcfTarget"] = name
    } else if targets.names.count == 1 {
      context.configuration["gobo-eiffel.workspaceEcfTarget"] = targets.names.first
    }
  })

private final class Targets: NSObject, XMLParserDelegate {
  var names: [String] = []
  func parser(
    _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
    qualifiedName: String?, attributes attributeDict: [String: String]
  ) {
    if elementName == "target", let name = attributeDict["name"], !names.contains(name) {
      names.append(name)
    }
  }
}
