import PluginAPI
import SwiftUI

struct ToolSettings {
  let defaults: UserDefaults
  let workspace: URL
  let language: String
  var folder: URL
  var isWorkspace: Bool { folder.standardizedFileURL.path == workspace.standardizedFileURL.path }

  func inheritedLabel(_ key: String, value: @autoclosure () -> String) -> String {
    if isWorkspace { return "Use Global Setting" }
    return stored(folder)[key] == nil ? "Inherit · " + value() : "Inherit"
  }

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
  @State private var confirmReset = false

  private var profile: ToolProfile { ToolProfile.builtin(settings.language) }

  var body: some View {
    let tools = model.tools
    let interpreter = profile.environmentFolder
    let language = model.language?.manifest.name ?? settings.language
    HStack {
      Image(systemName: "folder").font(.title2).foregroundStyle(.tint)
      VStack(alignment: .leading) {
        Text(settings.folder.lastPathComponent).fontWeight(.semibold)
        Text(settings.folder.path).font(.caption).foregroundStyle(.secondary).textSelection(
          .enabled)
      }
      Spacer()
      Label(language, systemImage: "chevron.left.forwardslash.chevron.right")
    }
    Section("Runtime") {
      LabeledContent("Project Root") {
        let folder = tools?.root.lastPathComponent ?? model.root.lastPathComponent
        Menu(settings["root"] == nil ? "Automatic · " + folder : folder) {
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
        if !settings.isWorkspace {
          Text(
            settings.inheritedLabel("environment", value: settings["environment"] ?? "Automatic")
          ).tag(nil as EnvironmentMode?)
        } else {
          Text("Automatic").tag(nil as EnvironmentMode?)
        }
        ForEach(EnvironmentMode.allCases, id: \.self) { mode in
          if mode != .automatic || !settings.isWorkspace {
            Text(mode.rawValue).tag(Optional(mode))
          }
        }
      }

      if let tools {
        if let interpreter, tools.choices[interpreter] != nil {
          pathMenu(interpreter, label: "Interpreter", tools: tools)
        }
        ForEach(tools.files.sorted(), id: \.self) { name in
          pathMenu(name, label: name, tools: tools)
        }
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
    }
    Section {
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
        let service = model.languageService
        Text(
          settings.inheritedLabel(
            "server", value: service.configuredServer.map(service.registry.displayName) ?? "None")
        ).tag(nil as String?)
        ForEach(model.languageService.servers) { server in
          Text(model.languageService.registry.displayName(server)).tag(Optional(server.id))
        }
        Text("None").tag(Optional(""))
      }
      if let registry = model.formatters {
        FormatterPicker(model: model, registry: registry)
      }

      if let tools {
        let names = tools.choices.keys.filter { $0 != interpreter && !tools.files.contains($0) }
          .sorted()
        if !names.isEmpty {
          DisclosureGroup("Executable Paths") {
            ForEach(names, id: \.self) { name in
              pathMenu(name, label: name, tools: tools)
            }
          }
        }
      }
    } header: {
      Text("Language Tools")
    } footer: {
      HStack {
        if !settings.isWorkspace {
          Text("Inherited values come from " + settings.workspace.lastPathComponent + ".")
        }
        Spacer()
        Button("Reset Project Tools…") { confirmReset = true }
          .alert("Reset project tools?", isPresented: $confirmReset) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
              settings.defaults.removeObject(forKey: settings.key(settings.folder))
              model.updateTools()
            }
          } message: {
            Text("Clear all " + language + " overrides for " + settings.folder.path + "?")
          }
      }
    }
  }

  private func pathMenu(_ name: String, label: String, tools: ToolContext) -> some View {
    LabeledContent(label) {
      let source = tools.source(name).rawValue
      let path = tools.paths[name]
      let value = path.map { ($0 as NSString).abbreviatingWithTildeInPath }
      Menu {
        Button("Automatic") {
          settings.pin(name, nil)
          model.updateTools()
        }
        ForEach(tools.choices[name] ?? [], id: \.self) { path in
          Button(path) {
            settings.pin(name, path)
            model.updateTools()
          }
        }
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
            tools.files.contains(name)
              || LanguageServerRegistry.executable(url.path) != nil
          {
            settings.pin(name, url.path)
            model.updateTools()
          }
        }
        if let path = tools.paths[name] {
          Button("Reveal in Finder") {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
          }
          Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
          }
        }
      } label: {
        Text(value.map { source + " · " + $0 } ?? source)
          .lineLimit(1).truncationMode(.middle)
      }.help(path ?? name)
    }
  }
}

enum ToolTab: String, CaseIterable {
  case project = "Project Tools"
  case paths = "Search Paths"
  case trust = "Trust"
  case status = "Status"

  var searchTerms: String {
    switch self {
    case .project:
      "project tools root runtime environment interpreter language server formatter executable paths reset"
    case .paths: "search paths folders"
    case .trust: "trust trusted projects revoke restricted forget"
    case .status:
      "status server restart refresh diagnostics versions report events issue environment details reload"
    }
  }

  static func matching(_ query: String) -> ToolTab? {
    let words = query.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty else { return nil }
    return allCases.first { tab in
      words.allSatisfy { tab.searchTerms.localizedCaseInsensitiveContains(String($0)) }
    }
  }
}

struct ToolPreferences: View {
  @State private var askTrust = false
  @ObservedObject var model: Workspace
  let tab: ToolTab

  var body: some View {
    switch tab {
    case .project:
      if let settings = model.toolSettings {
        ProjectTools(model: model, settings: settings).id(settings.folder)
      } else {
        Text("Open a file with language tools to configure this project.").foregroundStyle(
          .secondary)
      }
    case .paths: searchPaths
    case .trust: trust
    case .status:
      if let tools = model.tools {
        ServerDetails(model: model, tools: tools)
        ToolDetails(model: model, tools: tools).id(model.toolSnapshot)
      } else {
        Text(
          model.checkingTools
            ? "Checking tools…" : "Open a file with language tools to see its status."
        )
        .foregroundStyle(.secondary)
      }
    }
  }

  @ViewBuilder private var searchPaths: some View {
    let defaults = model.languageService.registry.preferences
    let paths = defaults.stringArray(forKey: "toolDirectories") ?? []
    Section {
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
    } header: {
      Text("Additional Search Paths")
    } footer: {
      Text("edit searches these folders for tools in all projects.")
    }
  }

  @ViewBuilder private var trust: some View {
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
