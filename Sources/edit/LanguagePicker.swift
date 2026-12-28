import PluginAPI
import SwiftUI

struct LanguagePicker: View {
  @ObservedObject var model: Workspace
  let theme: Theme
  let dismiss: () -> Void
  let showSettings: () -> Void
  @FocusState private var searching: Bool
  @State private var query = ""
  @State private var index = 0

  var body: some View {
    let choices = ([nil] + model.registry.languages.map(Optional.some)).filter {
      query.isEmpty || ($0?.manifest.name ?? "Unknown").localizedCaseInsensitiveContains(query)
    }
    VStack(spacing: 8) {
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(theme.muted)
        TextField("Search languages", text: $query).textFieldStyle(.plain)
          .focused($searching)
          .onSubmit { if choices.indices.contains(index) { choose(choices[index]) } }
          .onKeyPress(.downArrow) {
            index = min(index + 1, max(0, choices.count - 1))
            return .handled
          }
          .onKeyPress(.upArrow) {
            index = max(0, index - 1)
            return .handled
          }
      }.padding(6)
      Divider()
      ScrollViewReader { reader in
        ScrollView {
          VStack(spacing: 2) {
            ForEach(choices.indices, id: \.self) { i in
              let format = choices[i]
              Button {
                choose(format)
              } label: {
                HStack {
                  Text(format?.manifest.name ?? "Unknown")
                  Spacer()
                  if format?.manifest.id == model.language?.manifest.id {
                    Image(systemName: "checkmark").foregroundStyle(theme.accent)
                  }
                }.padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                  .background(
                    index == i ? theme.result : Color.clear, in: RoundedRectangle(cornerRadius: 6))
              }.buttonStyle(HoverButton()).id(i)
            }
          }
        }.frame(height: 222)
          .overlay {
            if choices.isEmpty { Text("No matching languages").foregroundStyle(theme.muted) }
          }
          .onChange(of: query) {
            index = 0
            reader.scrollTo(0)
          }
          .onChange(of: index, initial: true) { reader.scrollTo(index) }
      }
      Divider()
      if model.hasLanguageOverride {
        action("Reset to Automatic", icon: "arrow.counterclockwise", perform: model.resetLanguage)
      }
      action("Raw Bytes", icon: "number", perform: { model.viewBytes() })
      Divider()
      ServerStatus(model: model)
        .padding(8).background(theme.panel, in: RoundedRectangle(cornerRadius: 8))
      action("Tools & Trust…", icon: "gearshape", perform: showSettings)
    }.padding(10).frame(width: 254).font(.body).foregroundStyle(theme.text)
      .background(theme.background, in: RoundedRectangle(cornerRadius: 14))
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(theme.muted.opacity(0.45)))
      .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
      .onAppear {
        index = choices.firstIndex { $0?.manifest.id == model.language?.manifest.id } ?? 0
        searching = true
      }
      .onExitCommand { dismiss() }
  }

  private func choose(_ format: FileFormat?) {
    dismiss()
    model.selectLanguage(format)
  }

  private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
    Button {
      dismiss()
      perform()
    } label: {
      Label(title, systemImage: icon).frame(maxWidth: .infinity, alignment: .leading)
    }.buttonStyle(HoverButton(compact: true))
  }
}
