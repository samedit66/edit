import SwiftUI

struct SearchResults: View {
  @ObservedObject var search: ProjectSearch
  let theme: Theme

  @ViewBuilder private func label(_ result: SearchResult) -> some View {
    switch result {
    case .symbol(let symbol):
      Image(systemName: SymbolIcon(symbol: symbol.kind).rawValue).foregroundStyle(theme.accent)
        .padding(.leading, search.term.isEmpty ? CGFloat(min(symbol.depth, 8)) * 12 : 0)
      Text(symbol.name).strikethrough(symbol.deprecated)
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
        Image(systemName: hit.item.folder ? "folder" : "doc")
        Text(hit.item.name)
        Spacer()
        Text((hit.item.path as NSString).deletingLastPathComponent).foregroundStyle(theme.muted)
      }
    }
  }

  var body: some View {
    if search.visible {
      VStack(alignment: .leading, spacing: 0) {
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
                Text(title).foregroundStyle(theme.accent).lineLimit(1).truncationMode(.middle)
                  .padding(.top, 6)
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
    case .symbol(let symbol): symbol.url.path
    case .hit(let hit):
      hit.snippet == nil ? hit.item.path : "\(hit.item.path):\(hit.line):\(hit.column)"
    }
  }
}
