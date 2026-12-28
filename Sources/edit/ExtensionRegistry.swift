import Foundation
import PluginAPI

struct FileFormat: Sendable {
  let manifest: FormatManifest
  let editor: (any EditorProvider)?
  let preview: (any PreviewProvider)?
  let syntax: (any SyntaxProvider)?
  let viewer: (any ViewerProvider)?
  var editable: Bool { editor != nil }
}

struct ExtensionRegistry: Sendable {
  private(set) var embeddedSyntax: [String: any SyntaxProvider] = [:]
  private var formats: [String: FileFormat] = [:]
  private var namedFormats: [String: FileFormat] = [:]
  private(set) var languages: [FileFormat] = []
  var creatable: [FileFormat] { languages.filter { !$0.manifest.files.extensions.isEmpty } }
  private(set) var diagnostics: [String] = []

  static func installed() -> Self {
    var registry = builtins
    let directory = URL.applicationSupportDirectory.appendingPathComponent("edit/Plugins")
    if FileManager.default.fileExists(atPath: directory.path) { registry.load(directory) }
    return registry
  }

  let servers: [LanguageServerProvider]
  private let editors: [any EditorProvider]
  private let previews: [any PreviewProvider]
  private let syntaxes: [any SyntaxProvider]
  private let viewers: [any ViewerProvider]

  init(
    directories: [URL], servers: [LanguageServerProvider] = [],
    editors: [any EditorProvider] = [UTF8Editor()],
    previews: [any PreviewProvider] = [],
    syntaxes: [any SyntaxProvider] = [], viewers: [any ViewerProvider] = []
  ) {
    self.servers = servers
    self.editors = editors
    self.previews = previews
    self.syntaxes = syntaxes
    self.viewers = viewers
    for directory in directories { load(directory) }
  }

  func resolve(_ url: URL) -> FileFormat? {
    namedFormats[url.lastPathComponent] ?? formats[url.pathExtension.lowercased()]
  }

  private mutating func load(_ directory: URL) {
    do {
      let folders = try FileManager.default.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
      for folder in folders.sorted(by: { $0.path < $1.path }) where folder.hasDirectoryPath {
        let url = folder.appendingPathComponent("manifest.json")
        do {
          try register(FormatManifest.parse(Data(contentsOf: url)))
        } catch { diagnostics.append("\(url.path): \(error.localizedDescription)") }
      }
    } catch { diagnostics.append("\(directory.path): \(error.localizedDescription)") }
  }

  private mutating func register(_ manifest: FormatManifest) throws {
    guard !formats.values.contains(where: { $0.manifest.id == manifest.id }),
      !namedFormats.values.contains(where: { $0.manifest.id == manifest.id })
    else {
      throw InvalidManifest("Duplicate plugin id \(manifest.id)")
    }
    for ext in manifest.files.extensions where formats[ext] != nil {
      throw InvalidManifest("Extension .\(ext) is already registered")
    }
    for name in manifest.files.names where namedFormats[name] != nil {
      throw InvalidManifest("Filename \(name) is already registered")
    }
    if let server = manifest.languageServer, let id = server.default,
      !servers.contains(where: { $0.id == id && $0.languageID == server.languageId })
    {
      throw InvalidManifest("Unknown language server \(id)")
    }
    let editor = editors.first { $0.id == manifest.editor }
    if let id = manifest.editor, editor == nil {
      throw InvalidManifest("Unknown editor \(id)")
    }
    let preview = previews.first { $0.id == manifest.preview }
    let viewer = viewers.first { $0.id == manifest.viewer }
    if let id = manifest.preview, preview == nil { throw InvalidManifest("Unknown preview \(id)") }
    if let id = manifest.viewer, viewer == nil { throw InvalidManifest("Unknown viewer \(id)") }
    let syntax = syntaxes.first { $0.id == manifest.syntax }
    if let id = manifest.syntax, syntax == nil { throw InvalidManifest("Unknown syntax \(id)") }
    var labels: [String: any SyntaxProvider] = [:]
    if let syntax {
      for label in [manifest.id] + manifest.files.extensions { labels[label] = syntax }
    }
    for (label, id) in manifest.embeddedSyntax ?? [:] {
      guard let provider = syntaxes.first(where: { $0.id == id }) else {
        throw InvalidManifest("Unknown syntax \(id)")
      }
      guard labels[label] == nil else {
        throw InvalidManifest("Duplicate code block label \(label)")
      }
      labels[label] = provider
    }
    for label in labels.keys where embeddedSyntax[label] != nil {
      throw InvalidManifest("Code block label \(label) is already registered")
    }
    embeddedSyntax.merge(labels) { current, _ in current }
    let format = FileFormat(
      manifest: manifest, editor: editor, preview: preview, syntax: syntax, viewer: viewer)
    for ext in manifest.files.extensions { formats[ext] = format }
    for name in manifest.files.names { namedFormats[name] = format }
    if format.editable { languages.append(format) }
  }
}
