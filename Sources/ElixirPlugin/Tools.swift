import Foundation
import PluginAPI

package let elixirTools = ToolProfile(
  "elixir", markers: ["mix.exs"],
  server: .init(
    id: "elixir.expert", name: "Expert", languageID: "elixir", executable: "expert",
    arguments: ["--stdio"]),
  formatters: [
    .init(
      id: "mix", name: "Mix", language: "elixir", executable: "mix",
      arguments: ["format", "--stdin-filename", "{file}", "-"])
  ], automatic: ["mix"],
  configure: { context in
    for (name, tool) in [("elixir", "elixir"), ("erl", "erlang")] {
      let options = context.installed(
        name, bins: context.installs(tool), request: context.version(tool))
      context.use(name, candidates: options)
    }
    context.discover("mix", pin: context.pins["mix"])
    if context.paths["erl"] == nil { context.notes.append("Erlang runtime missing") }
  })
