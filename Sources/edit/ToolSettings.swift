import PluginAPI
import SwiftUI

struct ToolSettings {
  let defaults: UserDefaults
  let workspace: URL
  let language: String
  var folder: URL
  fileprivate func key(_ url: URL) -> String {
    "tools.1.\(language).\(url.standardizedFileURL.path)"
  }
  func stored(_ url: URL) -> [String: String] {
    defaults.dictionary(forKey: key(url)) as? [String: String] ?? [:]
  }
  subscript(_ name: String) -> String? {
    get { stored(folder)[name] ?? stored(workspace)[name] }
    nonmutating set {
      var entries = stored(folder)
      entries[name] = newValue
      defaults.set(entries, forKey: key(folder))
    }
  }
  func pin(_ name: String, _ path: String?) {
    guard let path else {
      self[name] = nil
      return
    }
    self[name] =
      path.hasPrefix(workspace.path + "/") ? String(path.dropFirst(workspace.path.count + 1)) : path
  }
  func path(_ name: String) -> String? {
    guard let value = self[name], !value.isEmpty else { return nil }
    if value.hasPrefix("/") { return value }
    let url = workspace.appendingPathComponent(value).standardizedFileURL
    return url.pathComponents.starts(with: workspace.pathComponents) ? url.path : "/missing"
  }
  var extra: [String] { defaults.stringArray(forKey: "toolDirectories") ?? [] }
}
extension Workspace {
  var toolSettings: ToolSettings? {
    guard let lang = languageService.language else { return nil }
    return ToolSettings(
      defaults: languageService.registry.preferences, workspace: root, language: lang,
      folder: tools?.detected?.package ?? root)
  }
  func updateTools() {
    projectEnvironment = nil
    refreshTools()
    formatterChanged()
    objectWillChange.send()
  }
}
extension View {
  func projectTrustAlert(_ model: Workspace, presented: Binding<Bool>) -> some View {
    self
      .alert("Trust this project?", isPresented: presented) {
        Button("Stay Restricted", role: .cancel) { model.trust.asked = true }
        Button("Trust Until Closed") { model.trustProject() }
        if model.trust.identity?.remember == true {
          Button("Always Trust This Project") { model.trustProject(remember: true) }
        }
      } message: {
        Text(
          model.root.path
            + "\n\nShell profiles, environment managers, language servers, formatters and commands can run project code with your permissions, access files and use the network."
        )
      }
  }
}

private struct ProjectTools: View {
  @ObservedObject var model: Workspace
  let settings: ToolSettings
  var body: some View {
    Section("Project Tools · " + (model.language?.manifest.name ?? settings.language)) {
      Text(settings.folder.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
      let tools = model.tools
      Menu("Project Root · " + (tools?.root.lastPathComponent ?? model.root.lastPathComponent)) {
        Button("Automatic · " + (tools?.detected?.marker ?? "Workspace")) {
          settings.pin("root", nil)
          model.updateTools()
        }
        ForEach(tools?.detected?.ancestors ?? [], id: \.self) { folder in
          Button(folder.path) {
            settings.pin("root", folder.path)
            model.updateTools()
          }
        }
      }
      Picker(
        "Environment",
        selection: Binding(
          get: { settings.stored(settings.folder)["environment"].flatMap(EnvironmentMode.init) },
          set: {
            settings["environment"] = $0?.rawValue
            model.updateTools()
          }
        )
      ) {
        if settings.folder != settings.workspace {
          Text("Inherit").tag(nil as EnvironmentMode?)
        } else {
          Text("Automatic").tag(nil as EnvironmentMode?)
        }
        ForEach(EnvironmentMode.allCases, id: \.self) { mode in
          if mode != .automatic || settings.folder != settings.workspace {
            Text(mode.rawValue).tag(Optional(mode))
          }
        }
      }
      Picker(
        "Language Server",
        selection: Binding(
          get: { settings.stored(settings.folder)["server"] },
          set: {
            settings["server"] = $0
            model.updateTools()
          }
        )
      ) {
        Text(settings.folder == settings.workspace ? "Use Global Setting" : "Inherit").tag(
          nil as String?)
        ForEach(model.languageService.servers) { server in
          Text(model.languageService.registry.displayName(server)).tag(Optional(server.id))
        }
        Text("None").tag(Optional(""))
      }
      if let registry = model.formatters {
        FormatterPicker(model: model, registry: registry)
      }
      ForEach((tools?.values.keys.sorted() ?? []), id: \.self) { key in
        Menu(key + " · " + (settings[key] ?? "Default")) {
          Button("Default") {
            settings[key] = nil
            model.updateTools()
          }
          ForEach(tools?.values[key] ?? [], id: \.self) { value in
            Button(value) {
              settings[key] = value
              model.updateTools()
            }
          }
        }
      }
      ForEach((tools?.choices.keys.map { $0 } ?? []).sorted(), id: \.self) { name in
        Menu(name + " · " + (tools?.source(name).rawValue ?? "Missing")) {
          Button("Automatic") {
            settings.pin(name, nil)
            model.updateTools()
          }
          ForEach(tools?.choices[name] ?? [], id: \.self) { path in
            Button(path) {
              settings.pin(name, path)
              model.updateTools()
            }
          }
          let profile = ToolProfile.builtin(settings.language)
          if name == profile.environmentFolder {
            Button("Choose Environment Folder…") {
              let panel = NSOpenPanel()
              panel.canChooseDirectories = true
              panel.canChooseFiles = false
              if panel.runModal() == .OK, let url = panel.url {
                if let path = profile.interpreter?(url) {
                  settings.pin(name, path)
                  model.updateTools()
                } else {
                  model.notice("No valid environment in this folder")
                }
              }
            }
          }
          Button("Choose…") {
            let panel = NSOpenPanel()
            if panel.runModal() == .OK, let url = panel.url,
              tools?.files.contains(name) == true
                || LanguageServerRegistry.executable(url.path) != nil
            {
              settings.pin(name, url.path)
              model.updateTools()
            }
          }
          if let path = tools?.paths[name] {
            Button("Reveal in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
            Button("Copy Path") {
              NSPasteboard.general.clearContents()
              NSPasteboard.general.setString(path, forType: .string)
            }
          }
        }
      }
      Button("Reset Project Tools") {
        settings.defaults.removeObject(forKey: settings.key(settings.folder))
        model.updateTools()
      }
    }
  }
}
struct ToolPreferences: View {
  @State private var askTrust = false
  @ObservedObject var model: Workspace
  var body: some View {
    let defaults = model.languageService.registry.preferences
    let paths = defaults.stringArray(forKey: "toolDirectories") ?? []
    if let identity = model.trust.identity {
      Section("Current Project") {
        LabeledContent(
          model.root.lastPathComponent, value: model.trust.permit == nil ? "Restricted" : "Trusted"
        )
        .help(identity.path)
        if model.trust.permit == nil {
          Button("Trust Project…") { askTrust = true }
        } else {
          Button("Revoke Project Trust") { model.trust.forget(identity.path) }
        }
      }.projectTrustAlert(model, presented: $askTrust)
    }
    if let tools = model.tools { ServerDetails(model: model, tools: tools) }
    if let settings = model.toolSettings {
      ProjectTools(model: model, settings: settings)
    }
    if let tools = model.tools {
      ToolDetails(model: model, tools: tools).id(model.toolSnapshot)
    }
    Section("Additional Search Paths") {
      ForEach(paths, id: \.self) { path in
        HStack {
          Text(path)
          Spacer()
          Button("Remove") {
            defaults.set(paths.filter { $0 != path }, forKey: "toolDirectories")
            model.updateTools()
          }
        }
      }
      Button("Add Folder…") {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let path = panel.url?.path, !paths.contains(path) {
          defaults.set(paths + [path], forKey: "toolDirectories")
          model.updateTools()
        }
      }
    }
    Section("Trusted Projects") {
      if model.trust.records.isEmpty { Text("No saved projects").foregroundStyle(.secondary) }
      ForEach(model.trust.records.keys.sorted(), id: \.self) { path in
        HStack {
          Text(path)
          Spacer()
          Button("Forget") {
            model.trust.forget(path)
            model.objectWillChange.send()
          }
        }
      }
    }
  }
}
