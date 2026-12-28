import Foundation

package struct CLIFormatter: Codable, Identifiable, Equatable, Sendable {
  package let id: String
  package var name: String
  package let language: String
  package var executable: String
  package var arguments: [String]
  package var selectionArguments: [String]
  package init(
    id: String, name: String, language: String, executable: String, arguments: [String],
    selectionArguments: [String] = []
  ) {
    self.id = id
    self.name = name
    self.language = language
    self.executable = executable
    self.arguments = arguments
    self.selectionArguments = selectionArguments
  }
}
package struct DetachedFiles: Equatable, Sendable {
  package let section: String
  package let reload: String
  package init(section: String, reload: String) {
    self.section = section
    self.reload = reload
  }
  package func options(_ paths: [String]) throws -> Data {
    try JSONEncoder().encode(["detachedFiles": paths])
  }
}

package struct ToolContext: Equatable, Sendable {
  package var root: URL
  package var detachedFiles: DetachedFiles?
  package var detected: ToolRoot? = nil
  package var environment: [String: String]
  package var environmentSource = "Shell"
  package var environmentError: String?
  package var environmentWarning: String?
  package var environmentStamp: Int?
  package var managed: Bool { environmentStamp != nil }
  package var paths: [String: String] = [:]
  package var choices: [String: [String]] = [:]
  package var notes: [String] = []
  package init(root: URL, detected: ToolRoot? = nil, environment: [String: String]) {
    self.root = root
    self.detected = detected
    self.environment = environment
  }
  package var pins: [String: String] = [:]
  package var files = Set<String>()
  package var values: [String: [String]] = [:]
  package var settings: [String: String] = [:]
  package var unavailable = Set<String>()
  package var serverStamps: [String: Int] = [:]
  package var versionArguments: [String: [String]] = [:]
  package var serverOptions: [String: Data] = [:]
  package var configuration: [String: String] = [:]
  package var preferredFormatter: String?
  package var blocked: String?
  package var arguments: [String: [String]] = [:]
  package func command(_ name: String) -> String { paths[name] ?? name }
}

package struct ToolRoot: Sendable, Equatable {
  package let package: URL
  package let ancestors: [URL]
  package let marker: String
  package init(package: URL, ancestors: [URL], marker: String) {
    self.package = package
    self.ancestors = ancestors
    self.marker = marker
  }
}

/// A compiled plugin describes tools. The host owns trust, settings and all process launches.
package struct ToolProfile: Sendable {
  package let language: String
  package var markers: [String]
  package var suffixes: [String]
  package var watched: [String]
  package var hints: [String]
  package var documentIDs: [String: String]
  package var implementationSources: Set<String>
  package var server: LanguageServerProvider?
  package var formatters: [CLIFormatter]
  package var automatic: [String]
  package var weak: @Sendable (URL, String) -> Bool
  package var environmentFolder: String?
  package var interpreter: (@Sendable (URL) -> String?)?
  package var prepare: @Sendable (inout ToolContext) -> Void
  package var configure: @Sendable (inout ToolContext) -> Void
  package init(
    _ language: String, markers: [String] = [], suffixes: [String] = [], hints: [String] = [],
    watched: [String] = [],
    documentIDs: [String: String] = [:], implementationSources: Set<String> = [],
    server: LanguageServerProvider? = nil,
    formatters: [CLIFormatter] = [], automatic: [String] = [],
    weak: @escaping @Sendable (URL, String) -> Bool = { _, _ in false },
    environmentFolder: String? = nil, interpreter: (@Sendable (URL) -> String?)? = nil,
    prepare: @escaping @Sendable (inout ToolContext) -> Void = { _ in },
    configure: @escaping @Sendable (inout ToolContext) -> Void = { _ in }
  ) {
    self.language = language
    self.markers = markers
    self.suffixes = suffixes
    self.watched = watched
    self.hints = hints
    self.documentIDs = documentIDs
    self.implementationSources = implementationSources
    self.server = server
    self.formatters = formatters
    self.automatic = automatic
    self.weak = weak
    self.environmentFolder = environmentFolder
    self.interpreter = interpreter
    self.prepare = prepare
    self.configure = configure
  }
}
