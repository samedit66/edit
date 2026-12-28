import SwiftUI

public struct FormatManifest: Decodable, Sendable {
  public struct Files: Decodable, Sendable {
    public let extensions: [String]
    public let names: [String]

    private enum CodingKeys: CodingKey { case extensions, names }

    public init(from decoder: Decoder) throws {
      let files = try decoder.container(keyedBy: CodingKeys.self)
      if files.contains(.names) {
        names = try files.decode([String].self, forKey: .names)
        extensions = []
        guard !names.isEmpty, Set(names).count == names.count,
          names.allSatisfy({ $0.wholeMatch(of: #/\.?[a-zA-Z0-9_][a-zA-Z0-9_-]*/#) != nil })
        else { throw InvalidManifest("Expected unique filenames without extensions") }
      } else {
        extensions = try files.decode([String].self, forKey: .extensions)
        names = []
        guard !extensions.isEmpty, Set(extensions).count == extensions.count,
          extensions.allSatisfy({ $0.wholeMatch(of: #/[a-z0-9][a-z0-9_+-]*/#) != nil })
        else { throw InvalidManifest("Expected unique lowercase extensions without dots") }
      }
    }
  }

  public struct Session: Decodable, Sendable {
    public enum Action: String, Decodable, Sendable {
      case save, closeFile, cancel, saveAndClose
    }
    public let title: String
    public let actions: [Action]
  }

  public struct Server: Decodable, Sendable {
    public let languageId: String
    public let `default`: String?
  }
  public let languageServer: Server?
  public let session: Session?
  public let apiVersion: Int
  public let id: String
  public let name: String
  public let files: Files
  public let editor: String?
  public let viewer: String?
  public let preview: String?
  public let syntax: String?
  public let embeddedSyntax: [String: String]?

  public static func parse(_ data: Data) throws -> Self {
    let manifest = try JSONDecoder().decode(Self.self, from: data)
    guard manifest.apiVersion == 1 else { throw InvalidManifest("Unsupported apiVersion") }
    let keys: Set<String> = [
      "apiVersion", "id", "name", "files", "editor", "viewer", "preview", "syntax",
      "embeddedSyntax", "session", "languageServer",
    ]
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      keys.isSuperset(of: object.keys), !object.values.contains(where: { $0 is NSNull }),
      let files = object["files"] as? [String: Any], files.count == 1
    else { throw InvalidManifest("Unknown field or null value") }
    guard manifest.id.wholeMatch(of: #/[a-z][a-z0-9._-]*/#) != nil,
      !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { throw InvalidManifest("Invalid id or name") }
    guard (manifest.editor != nil) != (manifest.viewer != nil),
      (manifest.preview == nil && manifest.syntax == nil) || manifest.editor != nil
    else { throw InvalidManifest("Use editor with optional preview and syntax, or viewer alone") }
    if let server = manifest.languageServer {
      guard manifest.editor != nil, !server.languageId.isEmpty,
        let fields = object["languageServer"] as? [String: Any],
        fields.count == (server.default == nil ? 1 : 2)
      else { throw InvalidManifest("Expected an editor and language server ID") }
    }
    if let session = manifest.session {
      guard manifest.editor != nil,
        let fields = object["session"] as? [String: Any], fields.count == 2,
        !session.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
        !session.actions.isEmpty, Set(session.actions).count == session.actions.count
      else { throw InvalidManifest("Expected an editor, session title and unique actions") }
    }
    if let aliases = manifest.embeddedSyntax {
      guard manifest.syntax != nil,
        aliases.keys.allSatisfy({
          $0.wholeMatch(of: #/[a-z0-9][a-z0-9_+.-]*/#) != nil
        })
      else { throw InvalidManifest("Expected syntax and lowercase code block labels") }
    }
    return manifest
  }
}

public struct InvalidManifest: LocalizedError {
  public let errorDescription: String?
  public init(_ reason: String) { errorDescription = reason }
}

public struct PluginContext {
  public let fontSize: Int
  public let accent: Color
  public var background = Color(red: 0.086, green: 0.11, blue: 0.14)
  public var text = Color.white
  public var muted = Color.gray
  public var warning = Color.orange
  public var valueColor: Color?
  public var numberColor: Color?
  public var stringLiteral = Color.green
  public var file: URL?
  public var root: URL?
  public var fragment: String?
  public var remoteImages = false
  public var openFile: (@MainActor (URL, String?) -> Void)?
  public var highlight: @Sendable (String, String) -> [SyntaxSpan] = { _, _ in [] }

  public init(fontSize: Int, accent: Color) {
    self.fontSize = fontSize
    self.accent = accent
  }
}

// Editable formats share the host's text buffer, search, undo and save lifecycle.
public protocol EditorProvider: Sendable {
  var id: String { get }
  func decode(_ data: Data) -> String?
  func encode(_ source: String) throws -> Data
}

public protocol PreviewProvider: Sendable {
  var id: String { get }
  @MainActor func preview(source: String, context: PluginContext) -> AnyView
}

public protocol ViewerProvider: Sendable {
  var id: String { get }
  // Return nil for an unrecognized file. Propagate I/O errors to the host.
  @MainActor func open(_ url: URL) throws -> (@MainActor (PluginContext) -> AnyView)?
}

public struct LanguageServerProvider: Codable, Sendable, Identifiable, Equatable {
  public let id: String
  public let name: String
  public let languageID: String
  public let executable: String
  public let arguments: [String]

  public init(id: String, name: String, languageID: String, executable: String, arguments: [String])
  {
    self.id = id
    self.name = name
    self.languageID = languageID
    self.executable = executable
    self.arguments = arguments
  }
}
