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
    context.runtime("elixir")
    context.runtime("erl")
    context.discover("mix", pin: context.pins["mix"])
    if context.paths["erl"] == nil { context.notes.append("Erlang runtime missing") }
  })
