import PluginAPI
import SwiftUI

struct ServerSettings: View {
  @ObservedObject var model: Workspace
  let language: String
  let fallback: String?
  @State private var draft: LanguageServerProvider?
  @State private var removal: LanguageServerProvider?

  var body: some View {
    let service = model.languageService
    let registry = service.registry
    let servers = registry.servers(language)
    let selected = registry.selected(language, fallback: fallback)
    Section {
      Picker(
        "Language Server",
        selection: Binding(
          get: { selected?.id },
          set: { if selected?.id != $0 { service.select($0, for: language) } }
        )
      ) {
        ForEach(servers) { server in Text(registry.displayName(server)).tag(Optional(server.id)) }
        Text("None").tag(nil as String?)
      }
      if language == service.language {
        ServerStatus(model: model, showCheckTime: true)
        ServerAction(model: model)
        if let advice = service.guidance { Text(advice).foregroundStyle(.secondary) }
      }
    }
    Section("Custom Servers") {
      Button("Add Server…", systemImage: "plus") {
        draft = LanguageServerProvider(
          id: UUID().uuidString, name: "", languageID: language, executable: "", arguments: [])
      }.buttonStyle(.borderedProminent)
      ForEach(servers.filter { !registry.builtins.contains($0) }) { server in
        HStack {
          VStack(alignment: .leading) {
            Text(server.name)
            Text(server.executable).font(.caption).foregroundStyle(.secondary)
              .lineLimit(1).truncationMode(.middle).help(server.executable)
          }
          Spacer()
          Button("Edit…") { draft = server }
          Button("Remove…") { removal = server }
        }
      }
    }
    .alert(
      "Remove “\(removal?.name ?? "")”?",
      isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
      presenting: removal
    ) { server in
      Button("Cancel", role: .cancel) {}
      Button("Remove", role: .destructive) {
        let active = service.configuredServer == server
        registry.remove(server)
        if active || selected == server {
          service.restart(server.languageID)
        } else {
          service.refresh()
        }
      }
    } message: { server in
      Text(
        "This removes the configuration for \(server.languageID) from edit. The executable stays on disk."
      )
    }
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
    if name != server.name,
      service.registry.servers(server.languageID).contains(where: {
        $0.id != server.id && $0.name == name
      })
    {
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
          if server.name.isEmpty
            || service.registry.selected(server.languageID, fallback: nil)?.id == server.id
          {
            service.select(server.id, for: server.languageID)
          } else {
            service.refresh()
          }
          dismiss()
        }.keyboardShortcut(.defaultAction).disabled(
          validation != nil)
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
