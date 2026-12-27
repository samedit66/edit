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
  func formatterChanged() {
    if formattingID != nil { editor.refactor.cancel() }
    objectWillChange.send()
  }
}

struct FormattingMenu: View {
  @ObservedObject var model: Workspace
  @Binding var draft: CLIFormatter?
  var body: some View {
    if let registry = model.formatters {
      Menu("Formatter") {
        Picker(
          "Formatter",
          selection: Binding(
            get: { registry.choice },
            set: {
              registry.choice = $0
              model.formatterChanged()
            })
        ) {
          Text(
            registry.choice == "auto"
              ? "Automatic · " + (model.formatter?.name ?? "Unavailable") : "Automatic"
          ).tag("auto")
          Text(
            model.serverFormatter.map { "Language Server · " + $0.name }
              ?? "Language Server (unavailable)"
          )
          .tag("server").disabled(model.serverFormatter == nil)
          ForEach(registry.tools) { tool in
            Text(tool.url == nil ? "\(tool.name) (missing)" : tool.name).tag(tool.id).disabled(
              tool.url == nil)
          }
          Text("None").tag("none")
        }.pickerStyle(.inline)
        Divider()
        Toggle(
          "Format on Save",
          isOn: Binding(
            get: { registry.onSave },
            set: {
              registry.onSave = $0
              model.formatterChanged()
            }))
        let options = registry.options
        Picker(
          "Tab Size",
          selection: Binding(
            get: { options.tabSize },
            set: {
              registry.options = FormattingOptions(tabSize: $0, insertSpaces: options.insertSpaces)
              model.formatterChanged()
            })
        ) {
          ForEach([2, 4, 8], id: \.self) { Text(String($0)).tag($0) }
        }
        Toggle(
          "Insert Spaces",
          isOn: Binding(
            get: { options.insertSpaces },
            set: {
              registry.options = FormattingOptions(tabSize: options.tabSize, insertSpaces: $0)
              model.formatterChanged()
            }))
        Divider()
        Button("Add Formatter…") {
          draft = CLIFormatter(
            id: UUID().uuidString, name: "", language: registry.language, executable: "",
            arguments: [], selectionArguments: [])
        }
        ForEach(registry.custom) { tool in Button("Edit \(tool.name)…") { draft = tool } }
      }
    }
  }
}

struct FormatterForm: View {
  @ObservedObject var model: Workspace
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
    if let registry = model.formatters, registry.language == tool.language {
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
          "{file}  {filename}  {directory}  {project}  {tabSize}  {insertSpaces}\n{startLine}  {startColumn}  {endLine}  {endColumn}  {lastLine}"
        ).font(.caption).textSelection(.enabled)
        let name = tool.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = registry.tools.contains {
          $0.id != tool.id && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }
        HStack {
          if registry.custom.contains(where: { $0.id == tool.id }) {
            Button("Remove", role: .destructive) {
              registry.remove(tool)
              model.formatterChanged()
              dismiss()
            }
          }
          if duplicate {
            Text("Name already used")
          } else if !tool.executable.isEmpty && tool.url == nil {
            Text("Executable not found")
          }
          Spacer()
          Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
          Button("Save and Use") {
            tool.name = name
            tool.arguments.removeAll(where: \.isEmpty)
            tool.selectionArguments.removeAll(where: \.isEmpty)
            registry.store(tool)
            model.formatterChanged()
            dismiss()
          }.keyboardShortcut(.defaultAction).disabled(
            name.isEmpty || duplicate || tool.executable.isEmpty || tool.url == nil)
        }
      }.padding(20).frame(width: 560)
    }
  }
}
