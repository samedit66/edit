import Foundation
import LanguageServer

struct FormattingRequest: Sendable {
  let source: String
  let file: URL
  let project: URL
  let selection: NSRange?
  let options: FormattingOptions

  func arguments(for formatter: CLIFormatter) throws -> [String] {
    var values = [
      "{file}": file.path, "{filename}": file.lastPathComponent,
      "{directory}": file.deletingLastPathComponent().path, "{project}": project.path,
      "{tabSize}": String(options.tabSize), "{insertSpaces}": String(options.insertSpaces),
    ]
    var args = formatter.arguments
    if let selection {
      guard !formatter.selectionArguments.isEmpty, selection.length > 0,
        let range = Range(selection, in: source)
      else { throw RefactorError("Selection formatting unavailable") }
      args = formatter.selectionArguments
      let lines = LineIndex(source)
      for (key, index) in [("start", range.lowerBound), ("end", range.upperBound)] {
        let offset = index.utf16Offset(in: source)
        let p = lines.position(offset)
        let start = String.Index(utf16Offset: offset - p.character, in: source)
        let column = source[start..<index].unicodeScalars.count + 1
        values["{\(key)Line}"] = String(p.line + 1)
        values["{\(key)Column}"] = String(column)
        if key == "end" { values["{lastLine}"] = String(column == 1 ? p.line : p.line + 1) }
      }
    }
    // A filename may itself contain a placeholder. Substitute only once.
    return args.map { argument in
      var result = ""
      var rest = argument[...]
      while let open = rest.firstIndex(of: "{"), let end = rest[open...].firstIndex(of: "}") {
        let token = String(rest[open...end])
        result += rest[..<open] + (values[token] ?? token)
        rest = rest[rest.index(after: end)...]
      }
      return result + rest
    }
  }
}

struct CLIFormatter: Codable, Identifiable, Equatable, Sendable {
  let id: String
  var name: String
  let language: String
  var executable: String
  var arguments: [String]
  var selectionArguments: [String]
  var url: URL? { LanguageServerRegistry.executable(executable) }
  static let python: [Self] = [
    Self(
      id: "ruff", name: "Ruff", language: "python", executable: "ruff",
      arguments: ["format", "--stdin-filename", "{file}", "-"],
      selectionArguments: [
        "format", "--stdin-filename", "{file}", "--range",
        "{startLine}:{startColumn}-{endLine}:{endColumn}", "-",
      ]),
    Self(
      id: "black", name: "Black", language: "python", executable: "black",
      arguments: ["--quiet", "--stdin-filename", "{file}", "-"],
      selectionArguments: [
        "--quiet", "--stdin-filename", "{file}", "--line-ranges={startLine}-{lastLine}", "-",
      ]),
    Self(
      id: "blue", name: "Blue", language: "python", executable: "blue",
      arguments: ["--quiet", "-"], selectionArguments: []),
  ]
}

enum FormattingProvider: Equatable {
  case server(String, Bool, Bool)
  case cli(CLIFormatter)
  var name: String {
    switch self {
    case .server(let name, _, _): name
    case .cli(let tool): tool.name
    }
  }
  func supports(selection: Bool) -> Bool {
    switch self {
    case .server(_, let full, let ranges): selection ? ranges : full
    case .cli(let tool): tool.url != nil && (!selection || !tool.selectionArguments.isEmpty)
    }
  }
}

struct FormatterRegistry {
  let preferences: UserDefaults
  let language: String
  var settings: ToolSettings? = nil
  var context: ToolContext? = nil
  private var key: String { "formatter." + language }
  var custom: [CLIFormatter] {
    get {
      guard let data = preferences.data(forKey: key + ".tools") else { return [] }
      return (try? PropertyListDecoder().decode([CLIFormatter].self, from: data)) ?? []
    }
    nonmutating set {
      preferences.set(try? PropertyListEncoder().encode(newValue), forKey: key + ".tools")
    }
  }
  var tools: [CLIFormatter] {
    (language == "python" ? CLIFormatter.python : []).map { tool in
      var result = tool
      result.executable = context?.command(tool.executable) ?? tool.executable
      return result
    } + custom
  }
  var choice: String {
    get { settings?["formatter"] ?? preferences.string(forKey: key) ?? "auto" }
    nonmutating set {
      if let settings {
        settings["formatter"] = newValue
      } else {
        preferences.set(newValue, forKey: key)
      }
    }
  }
  var onSave: Bool {
    get { preferences.bool(forKey: key + ".save") }
    nonmutating set { preferences.set(newValue, forKey: key + ".save") }
  }
  var options: FormattingOptions {
    get {
      let size = preferences.integer(forKey: key + ".size")
      let small = ["elixir", "html", "json", "javascript", "typescript", "css"].contains(language)
      return FormattingOptions(
        tabSize: [2, 4, 8].contains(size) ? size : small ? 2 : 4,
        insertSpaces: !preferences.bool(forKey: key + ".tabs"))
    }
    nonmutating set {
      preferences.set(newValue.tabSize, forKey: key + ".size")
      preferences.set(!newValue.insertSpaces, forKey: key + ".tabs")
    }
  }
  func resolve(server: FormattingProvider?) -> FormattingProvider? {
    switch choice {
    case "none": return nil
    case "server": return server
    case "auto":
      if let server { return server }
      return tools.first { $0.id == "ruff" && $0.url != nil }.map(FormattingProvider.cli)
    default: return tools.first { $0.id == choice }.map(FormattingProvider.cli)
    }
  }
}

extension Workspace {
  var indentation: Indentation {
    editorConfig.indentation(
      defaults: formatters?.options ?? FormattingOptions(tabSize: 4, insertSpaces: true))
  }
  var formatters: FormatterRegistry? {
    languageService.language.map {
      FormatterRegistry(
        preferences: languageService.registry.preferences, language: $0, settings: toolSettings,
        context: tools)
    }
  }
  var serverFormatter: FormattingProvider? {
    let caps = languageService.capabilities
    guard let name = languageService.selected?.name, caps.formatting || caps.rangeFormatting else {
      return nil
    }
    return .server(name, caps.formatting, caps.rangeFormatting)
  }
  var formatter: FormattingProvider? { formatters?.resolve(server: serverFormatter) }
}
