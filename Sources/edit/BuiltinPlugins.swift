import ElixirPlugin
import Foundation
import GitPlugin
import HTMLPlugin
import ImagePlugin
import JSONPlugin
import MarkdownPlugin
import PluginAPI
import PythonPlugin
import ShellPlugin
import SyntaxPlugins
import TOMLPlugin

struct UTF8Editor: EditorProvider {
  let id = "core.text"

  var rejectControls = false
  static let fallback = UTF8Editor(rejectControls: true)

  private func accepts(_ source: String) -> Bool {
    guard rejectControls else { return !source.utf8.contains(0) }
    return !source.unicodeScalars.contains {
      switch $0.value {
      case 0...8, 11...12, 14...31, 127...159: true
      default: false
      }
    }
  }

  func decode(_ data: Data) -> String? {
    guard let source = String(data: data, encoding: .utf8), accepts(source) else { return nil }
    return source
  }

  func encode(_ source: String) throws -> Data {
    guard accepts(source) else { throw EditError.format }
    return Data(source.utf8)
  }
}

extension ExtensionRegistry {
  static let builtins: ExtensionRegistry = {
    let bundle =
      Bundle.main.bundleIdentifier == "local.edit.texteditor" ? Bundle.main : Bundle.module
    return ExtensionRegistry(
      directories: [bundle.resourceURL!.appendingPathComponent("Plugins")],
      servers: ToolProfile.all.compactMap(\.server) + [tyServer],
      previews: [MarkdownPreview(), HTMLPreview(), SVGPreview()],
      syntaxes: [
        TokenSyntax.rust, TokenSyntax.swift, TokenSyntax.eiffel, XMLSyntax(), TokenSyntax.yaml,
        TokenSyntax.javascript, TokenSyntax.typescript, TokenSyntax.css, TokenSyntax.sql,
        TokenSyntax.diff, TokenSyntax.editorConfig, TokenSyntax.makefile, TokenSyntax.justfile,
        JSONSyntax(), TOMLSyntax(), HTMLSyntax(),
        GitMessageSyntax(), GitRebaseSyntax(), MarkdownSyntax(), PythonSyntax(), ElixirSyntax(),
        ShellSyntax(), ShellSessionSyntax(),
      ], viewers: [ImageViewer()])
  }()
}

extension ToolProfile {
  static let all = [pythonTools, elixirTools] + syntaxTools
  static func builtin(_ id: String) -> Self { all.first { $0.language == id } ?? Self(id) }
}
typealias ToolContext = PluginAPI.ToolContext
typealias ToolRoot = PluginAPI.ToolRoot
typealias CLIFormatter = PluginAPI.CLIFormatter
typealias Executable = PluginAPI.Executable
