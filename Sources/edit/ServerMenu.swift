import PluginAPI
import SwiftUI

struct ServerMenu: View {
  @ObservedObject var model: Workspace
  var service: LanguageService { model.languageService }
  @Binding var draft: LanguageServerProvider?

  @Binding var managing: Bool

  var body: some View {
    if let language = service.language {
      let servers = service.servers
      Toggle(
        "Semantic Highlighting",
        isOn: Binding(
          get: { service.semanticEnabled && service.capabilities.semanticTokens != nil },
          set: { service.semanticEnabled = $0 })
      )
      .disabled(service.capabilities.semanticTokens == nil)
      .help(
        service.capabilities.semanticTokens == nil
          ? "Server does not provide semantic tokens" : "Color symbols by type")
      Menu("Inlay Hints") {
        ForEach(HintSetting.allCases, id: \.self) { setting in
          Toggle(
            setting.rawValue,
            isOn: Binding(
              get: { service.enabled(setting) }, set: { service.setHint(setting, enabled: $0) })
          )
          .disabled(setting != .enabled && !service.enabled(.enabled))
        }
      }.disabled(!service.capabilities.inlayHints).help(
        service.capabilities.inlayHints
          ? "Show types and parameters" : "Server does not provide hints")
      Divider()
      Picker(
        "Language Server",
        selection: Binding(
          get: { service.selected?.id },
          set: { id in
            if service.selected?.id != id { service.select(id) }
          }
        )
      ) {
        ForEach(servers) { server in
          Text(server.name).tag(Optional(server.id))
        }
        Text("None").tag(nil as String?)
      }.pickerStyle(.inline)
      if service.selected != nil {
        Text(service.status)
        Button("Restart Server", action: service.restart)
      }
      Button("Add Server…") {
        draft = LanguageServerProvider(
          id: UUID().uuidString, name: "", languageID: language, executable: "", arguments: [])
      }
      if servers.contains(where: { !service.registry.builtins.contains($0) }) {
        Button("Manage Servers…") { managing = true }
      }
      Divider()
    }
  }
}

struct ServerManager: View {
  @ObservedObject var model: Workspace
  @Environment(\.dismiss) private var dismiss
  @State private var draft: LanguageServerProvider?

  var body: some View {
    let service = model.languageService
    let custom = service.servers.filter { !service.registry.builtins.contains($0) }
    VStack(alignment: .leading, spacing: 16) {
      Text("Manage Servers").font(.headline)
      ScrollView {
        VStack(spacing: 12) {
          ForEach(custom) { server in
            HStack {
              VStack(alignment: .leading) {
                Text(server.name)
                Text(server.executable).font(.caption).foregroundStyle(.secondary)
                  .lineLimit(1).truncationMode(.middle).help(server.executable)
              }
              Spacer()
              Button("Edit…") { draft = server }
              Button("Remove", role: .destructive) {
                service.registry.remove(server)
                if service.selected == server { service.restart() } else { service.refresh() }
                if custom.count == 1 { dismiss() }
              }
            }
          }
        }
      }.frame(height: min(260, CGFloat(custom.count) * 50))
      HStack {
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 480)
      .sheet(item: $draft) { ServerForm(service: service, server: $0) }
  }
}

struct ServerForm: View {
  @Environment(\.dismiss) private var dismiss
  let service: LanguageService
  let server: LanguageServerProvider
  @State private var name: String
  @State private var path: String
  @State private var arguments: String

  init(service: LanguageService, server: LanguageServerProvider) {
    self.service = service
    self.server = server
    _name = State(initialValue: server.name)
    _path = State(initialValue: server.executable)
    _arguments = State(initialValue: server.arguments.joined(separator: "\n"))
  }

  private var validation: String? {
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return "Enter a server name."
    }
    if service.servers.contains(where: { $0.id != server.id && $0.name == name }) {
      return "That name is already in use."
    }
    if !path.hasPrefix("/") || LanguageServerRegistry.executable(path) == nil {
      return "Choose an executable file."
    }
    return nil
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Language Server · \(server.languageID)").font(.headline)
      TextField("Name", text: $name)
      HStack {
        TextField("Absolute executable path", text: $path)
        Button("Choose…") {
          let panel = NSOpenPanel()
          if panel.runModal() == .OK, let url = panel.url { path = url.path }
        }
      }
      Text("Arguments · one per line").foregroundStyle(.secondary)
      TextEditorField(text: $arguments)
      Text(validation ?? "Runs in the project folder using standard input and output.")
        .font(.callout).foregroundStyle(.secondary)
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button(server.name.isEmpty ? "Add and Use" : "Save") {
          let provider = LanguageServerProvider(
            id: server.id, name: name, languageID: server.languageID,
            executable: path,
            arguments: arguments.split(whereSeparator: \.isNewline).map(String.init))
          service.registry.store(provider)
          if server.name.isEmpty || service.selected?.id == server.id {
            service.select(server.id)
          } else {
            service.refresh()
          }
          dismiss()
        }.keyboardShortcut(.defaultAction).disabled(
          validation != nil || service.language != server.languageID)
      }
    }.padding(24).frame(width: 460)
  }
}

private struct TextEditorField: View {
  @Binding var text: String
  var body: some View {
    SwiftUI.TextEditor(text: $text).font(.system(.body, design: .monospaced))
      .frame(height: 78).border(.secondary.opacity(0.35))
  }
}
