import Foundation
import LanguageServer

@MainActor final class DiagnosticStore {
  struct Entry {
    let items: [Problem]
    let resultID: String?
    let sequence: Int
  }
  private(set) var entries = [String: [URL: Entry]]()
  private var sequence = 0
  func next() -> Int {
    sequence += 1
    return sequence
  }
  func clear(_ language: String) { entries[language] = nil }
  func invalidate(_ url: URL, language: String) {
    entries[language, default: [:]][url.standardizedFileURL] = Entry(
      items: [], resultID: nil, sequence: next())
  }
  func accept(_ report: DiagnosticReport, language: String, sequence: Int) {
    let old = entries[language]?[report.url]
    guard sequence >= (old?.sequence ?? 0), let items = report.items ?? old?.items else { return }
    entries[language, default: [:]][report.url] = Entry(
      items: items, resultID: report.resultID, sequence: sequence)
  }
  func items(_ url: URL, language: String) -> [Problem] {
    entries[language]?[url.standardizedFileURL]?.items ?? []
  }
}
