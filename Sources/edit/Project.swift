import Foundation
import PluginAPI

struct Target {
  let root: URL
  var file: URL?
  var point: Position?

  var isNew = false

  init(_ argument: String, allowNew: Bool = false, useGitRoot: Bool = true) throws {
    let fs = FileManager.default
    var path = (argument as NSString).expandingTildeInPath
    if !fs.fileExists(atPath: path),
      let match = path.wholeMatch(of: #/(.+?):([0-9]+)(?::([0-9]+))?/#)
    {
      path = String(match.1)
      point = Position(line: Int(match.2) ?? 1, column: match.3.flatMap { Int($0) } ?? 1)
    }
    let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
    let parent = url.deletingLastPathComponent()
    if allowNew && !path.hasSuffix("/") && !fs.fileExists(atPath: url.path) {
      guard try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
        throw CocoaError(.fileNoSuchFile)
      }
      isNew = true
    } else {
      let info = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
      if info.isDirectory == true {
        root = url
        return
      }
      guard info.isRegularFile == true else {
        throw EditError.format
      }
    }
    file = url
    guard useGitRoot else {
      root = parent
      return
    }
    var folder = parent
    while folder.path != "/" && !fs.fileExists(atPath: folder.appendingPathComponent(".git").path) {
      folder = folder.deletingLastPathComponent()
    }
    root = folder.path == "/" ? parent : folder
  }
}

enum EditError: LocalizedError {
  case format, conflict, large
  var errorDescription: String? {
    switch self {
    case .format: "This file is not a supported UTF-8 text document."
    case .conflict: "The file changed on disk. Your edits are still open."
    case .large: "This file is too large for automatic text detection."
    }
  }
}

struct Document {
  static let automaticTextLimit = 8 * 1024 * 1024
  let format: FileFormat?
  private let editor: any EditorProvider
  private static let bom = Data([0xef, 0xbb, 0xbf])
  var hasBOM: Bool { editor is UTF8Editor && original.starts(with: Self.bom) }

  private func encoded(_ value: String, bom: Bool? = nil) throws -> Data {
    try Self.encode(value, using: editor, bom: bom ?? hasBOM)
  }

  static func encode(_ value: String, using editor: any EditorProvider, bom: Bool) throws -> Data {
    let bytes = try editor.encode(value)
    return editor is UTF8Editor && bom ? Self.bom + bytes : bytes
  }
  let url: URL
  private(set) var isNew = false
  init(new url: URL, registry: ExtensionRegistry) throws {
    let format = registry.resolve(url)
    guard format?.editable != false else { throw EditError.format }
    self.url = url
    self.format = format
    editor = format?.editor ?? UTF8Editor.fallback
    original = Data()
    text = ""
    isNew = true
  }

  private(set) var modified: Date?
  private(set) var original: Data
  private(set) var text: String
  init(_ url: URL, registry: ExtensionRegistry = .builtins) throws {
    try self.init(url, format: registry.resolve(url), allowLarge: false)
  }

  init(_ url: URL, format: FileFormat?, allowLarge: Bool = true) throws {
    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard info.isRegularFile == true else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    if let format {
      guard let provider = format.editor else { throw EditError.format }
      editor = provider
    } else {
      guard allowLarge || (info.fileSize ?? Int.max) <= Self.automaticTextLimit else {
        throw EditError.large
      }
      editor = UTF8Editor.fallback
    }
    self.url = url
    self.format = format
    if format == nil { modified = try Self.modificationDate(url) }
    original = try Data(contentsOf: url)
    let content =
      editor is UTF8Editor && original.starts(with: Self.bom)
      ? original.dropFirst(Self.bom.count) : original
    guard let decoded = editor.decode(content) else { throw EditError.format }
    text = decoded
  }

  private static func modificationDate(_ url: URL) throws -> Date? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
  }

  func hasSameModificationDate() throws -> Bool {
    guard let modified else { return false }
    return try Self.modificationDate(url) == modified
  }

  func replacingText(_ value: String) throws -> Self {
    var copy = self
    copy.original = try encoded(value)
    copy.text = value
    copy.modified = nil
    return copy
  }
  mutating func save(_ value: String, bom: Bool? = nil) throws {
    let bytes = try encoded(value, bom: bom)
    if isNew {
      try bytes.write(to: url, options: .withoutOverwriting)
      isNew = false
      original = bytes
      text = value
      return
    }
    guard bytes != original else { return }
    let current = try Document(url, format: format)
    guard current.original == original || current.original == bytes else {
      throw EditError.conflict
    }
    if current.original != bytes { try bytes.write(to: url, options: .atomic) }
    if format == nil { modified = try? Self.modificationDate(url) }
    original = bytes
    text = value
  }
}

enum SearchCase: CaseIterable, Sendable {
  case smart, match, ignore

  func isSensitive(to query: String) -> Bool {
    switch self {
    case .smart: query.contains(where: \.isUppercase)
    case .match: true
    case .ignore: false
    }
  }
}

struct Entry: Identifiable, Sendable {
  let url: URL
  let folder: Bool
  let path: String
  var modified: Date?
  var id: URL { url }
  var name: String { url.lastPathComponent }
  var depth: Int { path.filter { $0 == "/" }.count }

  static func list(_ root: URL) -> [Entry] {
    let keys: [URLResourceKey] = [
      .isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .contentModificationDateKey,
    ]
    guard
      let items = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants])
    else { return [] }
    var result: [Entry] = []
    for case let url as URL in items {
      if Task.isCancelled { return [] }
      guard let info = try? url.resourceValues(forKeys: Set(keys)), info.isSymbolicLink != true
      else { continue }
      let folder = info.isDirectory == true
      if folder && [".git", ".build", "node_modules", ".venv"].contains(url.lastPathComponent) {
        items.skipDescendants()
        continue
      }
      if folder || info.isRegularFile == true {
        // The enumerator can return /private/tmp for a root under /tmp.
        let relative = url.pathComponents.suffix(items.level).joined(separator: "/")
        result.append(
          Entry(
            url: root.appendingPathComponent(relative, isDirectory: folder), folder: folder,
            path: relative, modified: info.contentModificationDate))
      }
    }
    return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
  }

  func score(_ query: String, caseSensitive: Bool) -> Int? {
    let value = caseSensitive ? name : name.lowercased()
    if value == query { return 0 }
    if value.hasPrefix(query) { return 1 }
    if value.contains(query) { return 2 }
    let candidate = query.contains("/") ? (caseSensitive ? path : path.lowercased()) : value
    var rest = candidate[...]
    var gaps = 0
    for ch in query {
      guard let index = rest.firstIndex(of: ch) else { return nil }
      gaps += rest.distance(from: rest.startIndex, to: index)
      rest = rest[rest.index(after: index)...]
    }
    return 3 + gaps
  }
}

struct Hit: Sendable {
  let item: Entry
  var line = 1
  var column = 1
  var snippet: String?
  static func search(
    _ entries: [Entry], query: String, content: Bool, active: URL?, draft: String,
    searchCase: SearchCase = .smart, registry: ExtensionRegistry = .builtins
  )
    -> [Hit]
  {
    guard !query.isEmpty else { return [] }
    let sensitive = searchCase.isSensitive(to: query)
    if !content {
      let term = sensitive ? query : query.lowercased()
      let ranked: [(Int, Entry)] = entries.compactMap { item in
        item.score(term, caseSensitive: sensitive).map { ($0, item) }
      }
      return ranked.sorted { $0.0 < $1.0 }.prefix(100).map { Hit(item: $0.1) }
    }
    var hits: [Hit] = []
    for item in entries where !item.folder {
      if Task.isCancelled { break }
      guard let text = item.url == active ? draft : try? Document(item.url, registry: registry).text
      else { continue }
      for (i, line) in text.split(
        omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }
      ).enumerated() {
        if let range = line.range(of: query, options: sensitive ? [] : .caseInsensitive) {
          hits.append(
            Hit(
              item: item, line: i + 1,
              column: line.distance(from: line.startIndex, to: range.lowerBound) + 1,
              snippet: String(line.prefix(200))))
          if hits.count == 100 { return hits }
        }
      }
    }
    return hits
  }
}

struct Position: Equatable {
  var line = 1
  var column = 1
  func offset(in text: String) -> Int {
    var pos = Position()
    for i in text.indices {
      if pos.line >= line && (pos.column >= column || text[i].isNewline) {
        return i.utf16Offset(in: text)
      }
      if text[i].isNewline {
        pos.line += 1
        pos.column = 1
      } else {
        pos.column += 1
      }
    }
    return text.utf16.count
  }
  static func at(_ offset: Int, in text: String) -> Position {
    var pos = Position()
    for i in text.indices {
      if i.utf16Offset(in: text) >= offset { break }
      if text[i].isNewline {
        pos.line += 1
        pos.column = 1
      } else {
        pos.column += 1
      }
    }
    return pos
  }
}
