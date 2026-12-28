import Foundation
import LanguageServer
import PluginAPI

extension CLIFormatter { var url: URL? { LanguageServerRegistry.executable(executable) } }

struct FormattingRequest: Sendable {
  let source: String
  let file: URL
  let project: URL
  let selection: NSRange?
  let options: FormattingOptions
  var maxLineLength: Int? = nil

  func arguments(for formatter: CLIFormatter) throws -> [String] {
    var values = [
      "{file}": file.path, "{filename}": file.lastPathComponent,
      "{directory}": file.deletingLastPathComponent().path, "{project}": project.path,
      "{tabSize}": String(options.tabSize), "{insertSpaces}": String(options.insertSpaces),
    ]
    if let maxLineLength { values["{maxLineLength}"] = String(maxLineLength) }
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
    return try args.map { argument in
      var result = ""
      var rest = argument[...]
      while let open = rest.firstIndex(of: "{"), let end = rest[open...].firstIndex(of: "}") {
        let token = String(rest[open...end])
        if token == "{maxLineLength}" && maxLineLength == nil {
          throw RefactorError("Set max_line_length in .editorconfig to use {maxLineLength}")
        }
        result += rest[..<open] + (values[token] ?? token)
        rest = rest[rest.index(after: end)...]
      }
      return result + rest
    }
  }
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
  func resolved(_ tool: CLIFormatter) -> CLIFormatter {
    guard let context, !tool.executable.hasPrefix("/") else { return tool }
    var result = tool
    result.executable =
      LanguageServerRegistry.executable(tool.executable, path: context.environment["PATH"] ?? "")?
      .path ?? ""
    return result
  }
  var tools: [CLIFormatter] {
    ToolProfile.builtin(language).formatters.map { tool in
      var result = tool
      if context?.unavailable.contains(tool.id) == true {
        result.executable = ""
        return result
      }
      result.arguments = context?.arguments[tool.id] ?? tool.arguments
      result.executable = context?.command(tool.executable) ?? tool.executable
      return result
    } + custom.map(resolved)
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
  var hasIndentationPreference: Bool {
    preferences.object(forKey: key + ".size") != nil
      || preferences.object(forKey: key + ".tabs") != nil
  }
  func resetIndentation() {
    preferences.removeObject(forKey: key + ".size")
    preferences.removeObject(forKey: key + ".tabs")
  }
  var options: FormattingOptions {
    get {
      let size = preferences.integer(forKey: key + ".size")
      let tabs = preferences.object(forKey: key + ".tabs") as? Bool ?? (language == "makefile")
      let small = ["elixir", "html", "json", "javascript", "typescript", "css"].contains(language)
      return FormattingOptions(
        tabSize: (1...8).contains(size) ? size : small ? 2 : 4,
        insertSpaces: !tabs)
    }
    nonmutating set {
      preferences.set(newValue.tabSize, forKey: key + ".size")
      preferences.set(!newValue.insertSpaces, forKey: key + ".tabs")
    }
  }
  func resolve(server: FormattingProvider?) -> FormattingProvider? {
    guard context?.environmentError == nil else { return nil }
    switch choice {
    case "none": return nil
    case "server": return server
    case "auto":
      if let preferred = context?.preferredFormatter,
        let tool = tools.first(where: { $0.id == preferred && $0.url != nil })
      {
        return .cli(tool)
      }
      if let server { return server }
      let ids = ToolProfile.builtin(language).automatic
      return tools.first { ids.contains($0.id) && $0.url != nil }.map(FormattingProvider.cli)
    default: return tools.first { $0.id == choice }.map(FormattingProvider.cli)
    }
  }
}

extension Workspace {
  func setIndentation(size: Int? = nil, spaces: Bool? = nil) {
    guard let registry = formatters else { return }
    let base = usesDetectedIndentation ? indentation.options : registry.options
    registry.options = FormattingOptions(
      tabSize: size ?? base.tabSize, insertSpaces: spaces ?? base.insertSpaces)
    formatterChanged()
  }

  var usesDetectedIndentation: Bool {
    detectedIndentation != nil && !editorConfig.hasIndentationRules
      && formatters?.hasIndentationPreference != true
  }
  var indentation: Indentation {
    let defaults = formatters?.options ?? FormattingOptions(tabSize: 4, insertSpaces: true)
    if usesDetectedIndentation, let detectedIndentation {
      let size = detectedIndentation.size ?? defaults.tabSize
      return Indentation(spaces: detectedIndentation.spaces, size: size, width: size)
    }
    return editorConfig.indentation(defaults: defaults)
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
