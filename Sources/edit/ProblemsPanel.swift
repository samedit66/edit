import LanguageServer
import SwiftUI

struct ProblemRow: Identifiable {
  struct ID: Hashable {
    let language: String
    let url: URL
    let range: LSPRange
    let message: String
    let source: String?
    let code: String?
    let severity: Int
  }
  let id: ID
  let item: Problem
  var url: URL { id.url }
  var details: String { [item.source, item.code].compactMap { $0 }.joined(separator: " · ") }
  var target: DefinitionTarget {
    let start = item.range.start
    return DefinitionTarget(url: url, range: LSPRange(start: start, end: start))
  }
}

extension DiagnosticStore {
  func rows(file: URL? = nil, filter: String = "", levels: Set<Int> = [1, 2, 3, 4]) -> [ProblemRow]
  {
    var rows = [ProblemRow]()
    var seen = Set<ProblemRow.ID>()
    for (language, files) in entries {
      for (url, entry) in files where file == nil || url == file?.standardizedFileURL {
        for item in entry.items where levels.contains(item.severity) {
          let id = ProblemRow.ID(
            language: language, url: url, range: item.range, message: item.message,
            source: item.source, code: item.code, severity: item.severity)
          let row = ProblemRow(id: id, item: item)
          if !filter.isEmpty
            && ![item.message, url.path, row.details].contains(where: {
              $0.localizedCaseInsensitiveContains(filter)
            })
          {
            continue
          }
          if seen.insert(id).inserted { rows.append(row) }
        }
      }
    }
    return rows.sorted {
      let a = $0.item.range.start
      let b = $1.item.range.start
      return ($0.url.path, a.line, a.character, $0.item.severity, $0.item.message) < (
        $1.url.path, b.line, b.character, $1.item.severity, $1.item.message
      )
    }
  }
}

extension Workspace {
  func visitProblem(_ row: ProblemRow) {
    if document == nil {
      open(
        row.url,
        at: Position(
          line: row.item.range.start.line + 1, column: row.item.range.start.character + 1))
    } else {
      guard followLocation(row.target, label: "Problem") else { return }
    }
    selectedProblem = row.id
  }
  func fixProblem(_ row: ProblemRow) {
    visitProblem(row)
    guard document?.url.standardizedFileURL == row.url, languageService.language == row.id.language
    else { return }
    let revision = languageService.revision
    Task { [weak self] in
      for _ in 0..<100 {
        guard let self, self.languageService.revision == revision,
          self.document?.url.standardizedFileURL == row.url
        else { return }
        if self.languageService.ready, !self.languageService.capabilities.codeAction {
          self.notice("Quick Fix unavailable")
          return
        }
        if let span = LineIndex(self.editor.string).range(row.item.range),
          self.editor.diagnostics.contains(where: {
            $0.range == span && $0.message.hasPrefix(row.item.message)
          })
        {
          self.editor.requestActions(span, only: "quickfix")
          return
        }
        try? await Task.sleep(for: .milliseconds(30))
      }
      self?.notice("Problem no longer available")
    }
  }
  @objc func nextProblem() { stepProblem(1) }
  @objc func previousProblem() { stepProblem(-1) }
  private func stepProblem(_ delta: Int) {
    let rows = filteredProblems
    guard !rows.isEmpty else {
      notice("No matching problems")
      return
    }
    let start = rows.firstIndex { $0.id == selectedProblem } ?? (delta > 0 ? -1 : 0)
    visitProblem(rows[(start + delta + rows.count) % rows.count])
  }
  var filteredProblems: [ProblemRow] {
    if onlyCurrentProblems && document == nil { return [] }
    return languageService.problems.rows(
      file: onlyCurrentProblems ? document?.url : nil, filter: problemFilter, levels: problemLevels)
  }
}

struct ProblemsPanel: View {
  @ObservedObject var model: Workspace
  let theme: Theme
  @State private var collapsed = Set<URL>()
  private let icons = ["", "xmark.circle", "exclamationmark.triangle", "info.circle", "lightbulb"]
  func color(_ level: Int) -> Color {
    switch level {
    case 1: theme.error
    case 2: theme.warning
    case 3: theme.accent
    default: theme.muted
    }
  }
  var body: some View {
    let service = model.languageService
    let rows = model.filteredProblems
    let files = Dictionary(grouping: rows, by: \.url)
    VStack(spacing: 4) {
      HStack(spacing: 10) {
        Picker("Scope", selection: $model.onlyCurrentProblems) {
          Text(service.checksWorkspace ? "Project" : "Known Files").tag(false)
          Text("Current File").tag(true)
        }.labelsHidden().frame(width: 124)
        let counts = service.problems.totals
        ForEach(1...4, id: \.self) { level in
          Button {
            if !model.problemLevels.insert(level).inserted { model.problemLevels.remove(level) }
          } label: {
            HStack(spacing: 3) {
              Image(systemName: icons[level])
              if level <= 2 {
                Text(String(level == 1 ? counts.errors : counts.warnings)).monospacedDigit()
              }
            }.foregroundStyle(color(level)).opacity(model.problemLevels.contains(level) ? 1 : 0.35)
          }.help(["", "Errors", "Warnings", "Information", "Hints"][level])
        }
        TextField("Filter problems", text: $model.problemFilter).onSubmit {
          if let first = rows.first(where: { $0.id == model.selectedProblem }) ?? rows.first {
            model.visitProblem(first)
          }
        }
        if service.checkingProject { ProgressView().controlSize(.small).help("Checking project…") }
        Button(action: service.refreshProject) { Image(systemName: "arrow.clockwise") }.help(
          "Refresh Diagnostics")
      }.padding(.horizontal, 10).padding(.top, 4)
      if let error = service.projectError {
        Text(error).foregroundStyle(theme.warning).lineLimit(1).help(error)
      }
      if rows.isEmpty {
        Spacer()
        Text(emptyMessage).foregroundStyle(theme.muted)
        Spacer()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
              ForEach(files.keys.sorted(by: { $0.path < $1.path }), id: \.self) { url in
                let group = files[url] ?? []
                Button {
                  if !collapsed.insert(url).inserted { collapsed.remove(url) }
                } label: {
                  HStack {
                    Image(systemName: collapsed.contains(url) ? "chevron.right" : "chevron.down")
                      .frame(width: 12)
                    Text(model.search.path(url)).fontWeight(.medium).lineLimit(1).truncationMode(
                      .middle)
                    Text(String(group.count)).foregroundStyle(theme.muted)
                  }.padding(.vertical, 4)
                }
                if !collapsed.contains(url) {
                  ForEach(group) { row in rowView(row).id(row.id) }
                }
              }
            }.padding(.horizontal, 12)
          }.onChange(of: model.selectedProblem) { _, id in
            if let id {
              collapsed.remove(id.url)
              proxy.scrollTo(id)
            }
          }
        }
      }
    }
  }

  private var emptyMessage: String {
    let service = model.languageService
    if service.checkingProject { return "Checking project…" }
    if !model.problemFilter.isEmpty || model.problemLevels.count != 4 {
      return "No matching problems"
    }
    if !service.ready && !service.checksWorkspace { return "No active language server" }
    return service.checksWorkspace || model.onlyCurrentProblems
      ? "No problems found" : "No problems reported in known files"
  }
  private func rowView(_ row: ProblemRow) -> some View {
    let problem = row.item
    let point = problem.range.start
    return Button {
      model.visitProblem(row)
    } label: {
      HStack(spacing: 8) {
        Image(systemName: icons[problem.severity]).foregroundStyle(color(problem.severity))
        Text(problem.message).lineLimit(1).truncationMode(.tail)
        Spacer()
        Text(row.details).foregroundStyle(theme.muted).lineLimit(1)
        Text("\(point.line+1):\(point.character+1)").monospacedDigit().foregroundStyle(theme.accent)
      }.padding(.vertical, 3).padding(.leading, 18).padding(.trailing, 4).contentShape(Rectangle())
        .background(model.selectedProblem == row.id ? theme.result : Color.clear)
    }.help(problem.message).contextMenu {
      Button("Quick Fix…") { model.fixProblem(row) }
      Button("Copy Message") {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(problem.message, forType: .string)
      }
      ForEach(problem.related.indices, id: \.self) { i in
        let info = problem.related[i]
        Button(info.message) { model.follow(info.location) }
      }
    }
  }
}
