import Foundation
import PluginAPI

package let elixirTools = ToolProfile(
  "elixir", markers: ["mix.exs"],
  watched: ["mix.lock", ".formatter.exs"],
  server: .init(
    id: "elixir.expert", name: "Expert", languageID: "elixir", executable: "expert",
    arguments: ["--stdio"]),
  formatters: [
    .init(
      id: "mix", name: "Mix", language: "elixir", executable: "mix",
      arguments: ["format", "--stdin-filename", "{file}", "-"])
  ], automatic: ["mix"],
  configure: { context in
    context.versionArguments = ["elixir": ["--version"], "mix": ["--version"]]
    for parent in context.parents {
      guard let source = parent.smallText("mix.exs") else { continue }
      if let apps = source.firstMatch(of: /apps_path:\s*"([^"]+)"/), !source.contains("apps:"),
        context.root.deletingLastPathComponent().path
          == parent.appendingPathComponent(String(apps.1)).path
      {
        context.root = parent
      } else {
        context.notes.append("Check umbrella root · " + parent.lastPathComponent)
      }
      break
    }
    for (name, tool) in [("elixir", "elixir"), ("erl", "erlang")] {
      let options = context.installed(
        name, bins: context.installs(tool), request: context.version(tool))
      context.use(name, candidates: options)
    }
    context.discover("mix", pin: context.pins["mix"])
    if context.paths["erl"] == nil { context.notes.append("Erlang runtime missing") }
  })
