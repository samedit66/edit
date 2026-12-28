import SwiftUI

struct ToolSettings {
  let defaults: UserDefaults
  let workspace: URL
  let language: String
  var folder: URL
  private func key(_ url: URL) -> String { "tools.1.\(language).\(url.standardizedFileURL.path)" }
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
struct ToolContext: Equatable, Sendable {
  let root: URL
  var detected: ToolRoot? = nil
  var environment: [String: String]
  var paths: [String: String] = [:]
  var choices: [String: [String]] = [:]
  var notes: [String] = []
  func command(_ name: String) -> String { paths[name] ?? name }
}

extension Workspace {
  var toolSettings: ToolSettings? {
    guard let lang = languageService.language else { return nil }
    return ToolSettings(
      defaults: languageService.registry.preferences, workspace: root, language: lang,
      folder: tools?.detected?.package ?? root)
  }
  func refreshTools() {
    guard let settings = toolSettings else {
      tools = nil
      return
    }
    guard let file = document?.url, file.isInside(root) else {
      tools = nil
      return
    }
    let detected = ToolRoot.find(file, workspace: root, language: settings.language)
    var local = settings
    local.folder = detected.package
    let choice = detected.ancestors.first { $0.path == local.path("root") }
    var context = ToolContext(
      root: choice ?? detected.package, detected: detected,
      environment: Executable.environment(extra: settings.extra))
    if settings.language == "python" {
      context.python(pin: local.path("python"))
      context.discover("uv", pin: local.path("uv"))
    }
    let names =
      languageService.servers.map(\.executable)
      + (formatters?.tools.filter { !$0.executable.hasPrefix("/") }.map(\.id) ?? [])
    for name in names where !name.contains("/") {
      context.discover(name, pin: local.path(name))
    }
    tools = context
  }
  func updateTools() {
    refreshTools()
    formatterChanged()
    languageService.restart()
    objectWillChange.send()
  }
}
struct ToolMenu: View {
  @ObservedObject var model: Workspace
  let settings: ToolSettings
  var body: some View {
    Menu("Project Tools") {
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
      Menu("Language Server") {
        Button("Use Global Setting") {
          settings["server"] = nil
          model.updateTools()
        }
        ForEach(model.languageService.servers) { server in
          Button(server.name) {
            settings["server"] = server.id
            model.updateTools()
          }
        }
        Button("None") {
          settings["server"] = ""
          model.updateTools()
        }
      }
      ForEach((tools?.choices.keys.map { $0 } ?? []).sorted(), id: \.self) { name in
        Menu(name + " · " + (tools?.paths[name] ?? "Missing")) {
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
          if name == "python" {
            Button("Choose Environment Folder…") {
              let panel = NSOpenPanel()
              panel.canChooseDirectories = true
              panel.canChooseFiles = false
              if panel.runModal() == .OK, let url = panel.url {
                if let path = ToolContext.interpreter(in: url) {
                  settings.pin(name, path)
                  model.updateTools()
                } else {
                  model.notice("No Python virtual environment in this folder")
                }
              }
            }
          }
          Button("Choose…") {
            let panel = NSOpenPanel()
            if panel.runModal() == .OK, let url = panel.url,
              LanguageServerRegistry.executable(url.path) != nil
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
      ForEach(tools?.notes ?? [], id: \.self) { Text($0) }
      Button("Refresh Tools") { model.updateTools() }
    }
  }
}
struct ToolPreferences: View {
  @ObservedObject var model: Workspace
  var body: some View {
    let defaults = model.languageService.registry.preferences
    let paths = defaults.stringArray(forKey: "toolDirectories") ?? []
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
