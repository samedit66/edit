import Foundation
import LanguageServer

@MainActor final class DiagnosticStore {
  struct Entry {
    let items: [Problem]
    let resultID: String?
    let sequence: Int
  }
  private(set) var entries = [String: [URL: Entry]]()
  struct Counts {
    var errors = 0
    var warnings = 0
    var total = 0
  }
  private(set) var totals = Counts()
  private var counts = [String: Counts]()
  func count(_ url: URL) -> Counts { counts[url.standardizedFileURL.path] ?? Counts() }
  private func adjust(_ items: [Problem], at url: URL, sign: Int) {
    guard !items.isEmpty else { return }
    let errors = items.filter { $0.severity == 1 }.count * sign
    let warnings = items.filter { $0.severity == 2 }.count * sign
    func add(_ value: inout Counts) {
      value.errors += errors
      value.warnings += warnings
      value.total += sign * items.count
    }
    add(&totals)
    var path = url.path
    while !path.isEmpty && path != "/" {
      add(&counts[path, default: Counts()])
      if counts[path]?.total == 0 { counts[path] = nil }
      path = (path as NSString).deletingLastPathComponent
    }
  }
  private var sequence = 0
  func next() -> Int {
    sequence += 1
    return sequence
  }
  func clear(_ language: String) {
    if let removed = entries.removeValue(forKey: language) {
      for (url, entry) in removed { adjust(entry.items, at: url, sign: -1) }
    }
  }
  func invalidate(_ url: URL, language: String) {
    adjust(items(url, language: language), at: url.standardizedFileURL, sign: -1)
    entries[language, default: [:]][url.standardizedFileURL] = Entry(
      items: [], resultID: nil, sequence: next())
  }
  func accept(_ report: DiagnosticReport, language: String, sequence: Int) {
    let old = entries[language]?[report.url]
    guard sequence >= (old?.sequence ?? 0), let items = report.items ?? old?.items else { return }
    if report.items != nil {
      if let old { adjust(old.items, at: report.url, sign: -1) }
      adjust(items, at: report.url, sign: 1)
    }
    entries[language, default: [:]][report.url] = Entry(
      items: items, resultID: report.resultID, sequence: sequence)
  }
  func items(_ url: URL, language: String) -> [Problem] {
    entries[language]?[url.standardizedFileURL]?.items ?? []
  }
}
