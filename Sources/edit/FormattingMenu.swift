import LanguageServer
import SwiftUI

extension FormatterRegistry {
  func store(_ tool: CLIFormatter) {
    custom = custom.filter { $0.id != tool.id } + [tool]
    choice = tool.id
  }
  func remove(_ tool: CLIFormatter) {
    custom = custom.filter { $0.id != tool.id }
    if choice == tool.id { choice = "auto" }
  }
}

extension Workspace {
  func formatterChanged(_ language: String? = nil) {
    if language == nil || language == languageService.language {
      if formattingID != nil { editor.refactor.cancel() }
      editor.updateTabStops()
    }
    objectWillChange.send()
  }
}

struct FormatterPicker: View {
  @ObservedObject var model: Workspace
  let registry: FormatterRegistry
  var body: some View {
    let active = model.languageService.language == registry.language
    let server = active ? model.serverFormatter : nil
    Picker(
      "Formatter",
      selection: Binding(
        get: {
          if let settings = registry.settings {
            return settings.stored(settings.folder)["formatter"]
          }
          return Optional(registry.choice)
        },
        set: {
          if let choice = $0 {
            registry.choice = choice
          } else {
            registry.settings?["formatter"] = nil
          }
          model.formatterChanged(registry.language)
        })
    ) {
      if let settings = registry.settings {
        Text(
          settings.inheritedLabel(
            "formatter",
            value: registry.choice == "none"
              ? "None" : registry.resolve(server: server)?.name ?? "Unavailable")
        ).tag(nil as String?)
      }
      Text(
        active && registry.choice == "auto"
          ? "Automatic · " + (registry.resolve(server: server)?.name ?? "Unavailable") : "Automatic"
      ).tag(Optional("auto"))
      Text(
        server.map { "Language Server · " + $0.name }
          ?? (active ? "Language Server (unavailable)" : "Language Server")
      )
      .tag(Optional("server")).disabled(active && server == nil)
      ForEach(registry.tools) { tool in
        Text(tool.url == nil ? "\(tool.name) (missing)" : tool.name).tag(Optional(tool.id))
          .disabled(
            tool.url == nil)
      }
      Text("None").tag(Optional("none"))
    }
  }
}

struct FormattingSettings: View {
  @ObservedObject var model: Workspace
  let registry: FormatterRegistry
  @State private var draft: CLIFormatter?
  var body: some View {
    Section {
      FormatterPicker(model: model, registry: registry)
      Toggle(
        "Format on Save",
        isOn: Binding(
          get: { registry.onSave },
          set: {
            registry.onSave = $0
            model.formatterChanged(registry.language)
          }))
      let options = registry.options
      Picker(
        "Tab Size",
        selection: Binding(
          get: { options.tabSize },
          set: {
            registry.options = FormattingOptions(tabSize: $0, insertSpaces: options.insertSpaces)
            model.formatterChanged(registry.language)
          })
      ) {
        ForEach(Set([2, 4, 8, options.tabSize]).sorted(), id: \.self) { Text(String($0)).tag($0) }
      }
      Toggle(
        "Insert Spaces",
        isOn: Binding(
          get: { options.insertSpaces },
          set: {
            registry.options = FormattingOptions(tabSize: options.tabSize, insertSpaces: $0)
            model.formatterChanged(registry.language)
          }))
    }
    Section {
      Button("Add Formatter…", systemImage: "plus") {
        draft = CLIFormatter(
          id: UUID().uuidString, name: "", language: registry.language,
          executable: "", arguments: [], selectionArguments: [])
      }.buttonStyle(.borderedProminent)
      ForEach(registry.tools) { tool in
        let url = tool.url
        HStack {
          Image(systemName: "terminal")
          VStack(alignment: .leading) {
            Text(tool.name)
            Text(url?.path ?? tool.executable).font(.caption.monospaced()).foregroundStyle(
              .secondary
            )
            .lineLimit(1).truncationMode(.middle).help(url?.path ?? tool.executable)
          }
          Spacer()
          if case .cli(let selected) = model.formatter, selected == tool {
            Text("Active").foregroundStyle(.tint)
          }
          Text(url == nil ? "Missing" : "Available").foregroundStyle(
            url == nil ? Color.orange : .green)
          if let original = registry.custom.first(where: { $0.id == tool.id }) {
            Button("Edit…") { draft = original }
          }
        }
      }
    } header: {
      Text("Formatters")
    }
    .sheet(item: $draft) { FormatterForm(model: model, registry: registry, tool: $0) }
  }
}

struct FormatterForm: View {
  @ObservedObject var model: Workspace
  let registry: FormatterRegistry
  @State var tool: CLIFormatter
  @Environment(\.dismiss) private var dismiss
  func field(_ title: String, _ args: Binding<[String]>) -> some View {
    VStack(alignment: .leading) {
      Text(title)
      SwiftUI.TextEditor(
        text: Binding(
          get: { args.wrappedValue.joined(separator: "\n") },
          set: { args.wrappedValue = $0.components(separatedBy: "\n") })
      ).font(.system(.body, design: .monospaced)).frame(height: 100).border(Color.secondary)
    }
  }
  var body: some View {

    VStack(alignment: .leading, spacing: 12) {
      Text("CLI Formatter · " + tool.language).font(.headline)
      TextField("Name", text: $tool.name)
      HStack {
        TextField("Executable name or absolute path", text: $tool.executable)
        Button("Choose…") {
          let panel = NSOpenPanel()
          if panel.runModal() == .OK, let url = panel.url { tool.executable = url.path }
        }
      }
      Text(
        "Reads UTF-8 from stdin and writes the full document to stdout. One argument per line, without shell quotes."
      ).font(.caption)
      HStack {
        field("Document arguments", $tool.arguments)
        field("Selection arguments (optional)", $tool.selectionArguments)
      }
      Text(
        "{file}  {filename}  {directory}  {project}  {tabSize}  {insertSpaces}  {maxLineLength}\n{startLine}  {startColumn}  {endLine}  {endColumn}  {lastLine}"
      ).font(.caption).textSelection(.enabled)
      let name = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
      let duplicate = registry.tools.contains {
        $0.id != tool.id && $0.name.caseInsensitiveCompare(name) == .orderedSame
      }
      HStack {
        if registry.custom.contains(where: { $0.id == tool.id }) {
          Button("Remove", role: .destructive) {
            registry.remove(tool)
            model.formatterChanged(registry.language)
            dismiss()
          }
        }
        if duplicate {
          Text("Name already used")
        } else if !tool.executable.isEmpty && registry.resolved(tool).url == nil {
          Text("Executable not found")
        }
        Spacer()
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save and Use") {
          tool.name = name
          tool.arguments.removeAll(where: \.isEmpty)
          tool.selectionArguments.removeAll(where: \.isEmpty)
          registry.store(tool)
          model.formatterChanged(registry.language)
          dismiss()
        }.keyboardShortcut(.defaultAction).disabled(
          name.isEmpty || duplicate || tool.executable.isEmpty || registry.resolved(tool).url == nil
        )
      }
    }.padding(20).frame(width: 560)
  }
}

private struct IndentationControls: View {
  @ObservedObject var model: Workspace

  var body: some View {
    if let registry = model.formatters {
      let indent = model.indentation
      Picker(
        "Indent Size",
        selection: Binding(
          get: { indent.size },
          set: { model.setIndentation(size: $0) })
      ) {
        ForEach(Set([2, 4, 8, indent.size]).sorted(), id: \.self) { Text(String($0)).tag($0) }
      }.disabled(model.editorConfig.fixesSize(spaces: indent.spaces))
      Toggle(
        "Insert Spaces",
        isOn: Binding(
          get: { indent.spaces },
          set: { model.setIndentation(spaces: $0) })
      ).disabled(model.editorConfig.fixesStyle)
      if registry.hasIndentationPreference && !model.editorConfig.hasIndentationRules {
        Button("Reset Language Indentation") {
          registry.resetIndentation()
          model.formatterChanged()
        }
      }
    }
  }
}

struct IndentationMenu: View {
  @ObservedObject var model: Workspace

  var body: some View {
    let indent = model.indentation
    let ending = model.newline == "\r\n" ? "CRLF" : model.newline == "\r" ? "CR" : "LF"
    let sources = Set(model.editorConfig.origins.values).sorted { $0.path < $1.path }
    Menu {
      if model.usesDetectedIndentation { Text("Detected from File") }
      IndentationControls(model: model)
      Text("Tab Width: \(indent.width)")
      if let limit = model.editorConfig.maxLineLength { Text("Line Guide: \(limit)") }
      Text("Line Ending: \(ending)")
      if !sources.isEmpty {
        Divider()
        ForEach(sources, id: \.self) { url in
          Button(sources.count == 1 ? "Open .editorconfig" : "Open " + url.path) { model.open(url) }
        }
      }
    } label: {
      Text("\(indent.spaces ? "Spaces" : "Tabs"): \(indent.size)  \(ending)")
    }.menuStyle(.borderlessButton).fixedSize().help(
      sources.isEmpty ? "Indentation and Line Ending" : sources.map(\.path).joined(separator: "\n"))
  }
}
