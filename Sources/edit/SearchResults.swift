import SwiftUI

struct SearchResults: View {
  @ObservedObject var search: ProjectSearch
  let theme: Theme

  private func highlighted(_ name: String) -> Text {
    var text = AttributedString(name)
    for range in NameMatch(name, search.term)?.ranges ?? [] {
      if let span = Range(range, in: text) { text[span].foregroundColor = theme.accent }
    }
    return Text(text)
  }

  @ViewBuilder private func label(_ result: SearchResult) -> some View {
    switch result {
    case .reference(let row):
      Text(row.label).monospacedDigit().foregroundStyle(theme.muted)
      if let text = row.preview {
        if let span = row.emphasis {
          HStack(spacing: 0) {
            Text(String(text[..<span.lowerBound])).truncationMode(.head)
            Text(String(text[span])).foregroundColor(theme.accent).layoutPriority(1)
            Text(String(text[span.upperBound...])).truncationMode(.tail)
          }.font(Font(Typography.font(13)))
        } else {
          Text(text).font(Font(Typography.font(13)))
        }
      } else {
        Text(row.target.url.lastPathComponent)
      }
    case .symbol(let symbol):
      Image(systemName: SymbolIcon(symbol: symbol.kind).rawValue).foregroundStyle(theme.accent)
        .padding(.leading, search.term.isEmpty ? CGFloat(min(symbol.depth, 8)) * 12 : 0)
      highlighted(symbol.name).strikethrough(symbol.deprecated)
      Spacer()
      if search.mode == .workspaceSymbols {
        if let container = symbol.container { Text(container).foregroundStyle(theme.muted) }
        Text(search.path(symbol.url)).foregroundStyle(theme.muted).truncationMode(.middle)
      } else if let context = symbol.container ?? symbol.detail {
        Text(context).foregroundStyle(theme.muted)
      }
      if let line = symbol.target?.selectionRange.start.line, (0..<Int.max).contains(line) {
        Text(String(line + 1)).monospacedDigit().foregroundStyle(theme.muted)
      }
    case .hit(let hit):
      if let snippet = hit.snippet {
        Text("\(hit.line)").foregroundStyle(theme.muted)
        Text(snippet).font(Font(Typography.font(13)))
      } else {
        if hit.item.folder {
          Image(systemName: "folder")
        } else {
          FileIcon(name: hit.item.name)
        }
        Text(hit.item.name)
        Spacer()
        Text((hit.item.path as NSString).deletingLastPathComponent).foregroundStyle(theme.muted)
      }
    }
  }

  var body: some View {
    if search.visible {
      VStack(alignment: .leading, spacing: 0) {
        if search.mode == .references, let session = search.lastReferences {
          HStack {
            Text(session.name).bold().lineLimit(1)
            Text(search.referenceCount).foregroundStyle(theme.muted)
            Spacer()
            Button {
              search.refreshReferences()
            } label: {
              Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain).focusable(false).help("Refresh References")
            .disabled(
              search.searching || session.originChanged
                || search.model.languageService.selected?.id != session.serverID)
            Toggle(
              "Include Declaration",
              isOn: Binding(
                get: { session.includeDeclaration }, set: { _ in search.toggleDeclaration() })
            )
            .toggleStyle(.checkbox).focusable(false)
            .disabled(
              search.searching || session.stale
                || search.model.languageService.selected?.id != session.serverID)
          }.padding(5)
          if session.stale {
            Text("References changed. Run Find All References again.").foregroundStyle(
              theme.warning)
          }
          Divider()
        }
        if search.results.isEmpty {
          Text(search.searching ? "Searching…" : search.message).padding()
        } else {
          matches.opacity(search.searching ? 0.6 : 1).disabled(search.searching)
          Divider().padding(.vertical, 7)
          HStack {
            Text("↑↓  Navigate")
            Spacer()
            Text("↩  Open")
            Spacer()
            Text("esc  Close")
          }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 2)
        }
      }.buttonStyle(HoverButton()).font(.system(size: 13)).foregroundStyle(theme.text)
        .padding(9).frame(width: 460, alignment: .leading).panelGlass(radius: 18)
        .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
    }
  }

  private var matches: some View {
    let rows = search.results
    return ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          ForEach(rows.indices, id: \.self) { i in
            let row = rows[i]
            VStack(alignment: .leading, spacing: 0) {
              if let title = row.group, i == 0 || rows[i - 1].group != title {
                HStack {
                  FileIcon(name: (title as NSString).lastPathComponent)
                  Text(title).foregroundStyle(theme.accent).lineLimit(1).truncationMode(.middle)
                }.padding(.top, 6)
              }
              Button {
                search.select(i)
              } label: {
                HStack { label(row) }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                  .padding(6).contentShape(Rectangle())
              }.background(
                i == search.selectedIndex ? theme.result : .clear,
                in: RoundedRectangle(cornerRadius: 9)
              )
              .accessibilityAddTraits(i == search.selectedIndex ? .isSelected : [])
              .help(row.hint)
            }.id(i)
          }
        }
      }.frame(
        height: min(
          340,
          CGFloat(rows.count) * 32 + CGFloat(Set(rows.prefix(11).compactMap(\.group)).count) * 25)
      )
      .onAppear { proxy.scrollTo(search.selectedIndex) }
      .onChange(of: search.selectedIndex) { proxy.scrollTo(search.selectedIndex) }
    }
  }
}

extension SearchResult {
  var hint: String {
    switch self {
    case .reference(let row): "\(row.path):\(row.label)"
    case .symbol(let symbol): symbol.url.path
    case .hit(let hit):
      hit.snippet == nil ? hit.item.path : "\(hit.item.path):\(hit.line):\(hit.column)"
    }
  }
}
