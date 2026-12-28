import Foundation
import LanguageServer

struct ReferenceRow: Sendable {
  let index: Int
  let target: DefinitionTarget
  let path: String
  var preview: String?
  var fullLine: String?
  var emphasis: Range<String.Index>?
  var point: LSPPosition { target.selectionRange.start }
  var label: String { "\(point.line+1):\(point.character+1)" }

  // LSP may return an entire expression. Emphasize the name only when
  // unambiguous. The jump always uses the original server range.
  mutating func render(_ source: String, lines: LineIndex, word: String) {
    guard let span = lines.range(target.selectionRange, strict: true) else { return }
    let text = source as NSString
    let line = text.lineRange(for: NSRange(location: span.location, length: 0))
    let start = max(line.location, span.location - 90)
    let end = min(NSMaxRange(line), span.location + 240)
    let value = text.substring(with: NSRange(location: start, length: end - start))
      .trimmingCharacters(in: .newlines)
    preview = value
    // Bound storage for generated files with thousands of matches on a single line.
    if line.length <= 2048 {
      fullLine = text.substring(with: line).trimmingCharacters(in: .newlines)
    } else {
      fullLine = (start > line.location ? "…" : "") + value + (end < NSMaxRange(line) ? "…" : "")
    }
    let relative = NSRange(
      location: span.location - start, length: min(span.length, end - span.location))
    guard let range = Range(relative, in: value) else { return }
    let part = value[range]
    if let match = part.range(of: word), part[match.upperBound...].range(of: word) == nil {
      emphasis = match
    } else {
      emphasis = range
    }
  }
}

@MainActor final class ReferenceSession {
  let name: String
  let origin: URL
  let position: LSPPosition
  let language: String
  let serverID: String
  let includeDeclaration: Bool
  var rows: [ReferenceRow] = []
  var selected: Int?
  var filter = ""
  var originHash: Int?
  var pendingSelection: DefinitionTarget?
  var originChanged = false
  private var publishTask: Task<Void, Never>?
  var hashes: [URL: Int] = [:]
  var stale = false
  private(set) var urls: Set<URL> = []
  var files: Int { urls.count }
  private var loader: Task<Void, Never>?
  init(
    name: String, origin: URL, position: LSPPosition, language: String, serverID: String,
    includeDeclaration: Bool
  ) {
    self.name = name
    self.origin = origin
    self.position = position
    self.language = language
    self.serverID = serverID
    self.includeDeclaration = includeDeclaration
  }

  func cancel() {
    publishTask?.cancel()
    loader?.cancel()
    loader = nil
  }
  func load(
    _ targets: [DefinitionTarget], model: Workspace, update: @escaping @MainActor () -> Void
  ) {
    let groups = Dictionary(
      grouping: targets.filter { target in
        let p = target.selectionRange.start
        return target.url.isFileURL && [nil, "", "localhost"].contains(target.url.host)
          && (0..<Int.max).contains(p.line) && (0..<Int.max).contains(p.character)
      }, by: { $0.url.standardizedFileURL })
    let active = model.document?.url.standardizedFileURL
    let urls = groups.keys.sorted {
      if ($0 == active) != ($1 == active) { return $0 == active }
      return $0.path < $1.path
    }
    self.urls = Set(urls)
    var batches: [Range<Int>] = []
    for url in urls {
      let start = rows.count
      let path = model.search.path(url)
      let sorted = groups[url, default: []].sorted {
        let a = $0.selectionRange.start
        let b = $1.selectionRange.start
        return (a.line, a.character) < (b.line, b.character)
      }
      // Expert may report the same declaration via both /tmp and /private/tmp.
      var previous: LSPPosition?
      for target in sorted where target.selectionRange.start != previous {
        previous = target.selectionRange.start
        rows.append(ReferenceRow(index: rows.count, target: target, path: path))
      }
      batches.append(start..<rows.count)
    }
    let draft = model.editor.string
    let registry = model.registry
    let initial = rows
    loader = Task.detached(priority: .userInitiated) { [weak self, name, batches] in
      for (url, batch) in zip(urls, batches) {
        if Task.isCancelled { return }
        let source: String
        if url == active {
          source = draft
        } else {
          guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
            size <= Document.automaticTextLimit,
            let doc = try? Document(url, registry: registry)
          else { continue }
          source = doc.text
        }
        let lines = LineIndex(source)
        var rendered = Array(initial[batch])
        for i in rendered.indices {
          if Task.isCancelled { return }
          rendered[i].render(source, lines: lines, word: name)
        }
        let hash = source.hashValue
        await self?.publish(rendered, batch: batch, url: url, hash: hash, update: update)
      }
    }
  }

  private func publish(
    _ rendered: [ReferenceRow], batch: Range<Int>, url: URL, hash: Int,
    update: @escaping @MainActor () -> Void
  ) {
    guard !Task.isCancelled else { return }
    rows.replaceSubrange(batch, with: rendered)
    hashes[url] = hash
    guard publishTask == nil else { return }
    publishTask = Task { [weak self] in
      do { try await Task.sleep(for: .milliseconds(45)) } catch { return }
      self?.publishTask = nil
      update()
    }
  }
}
