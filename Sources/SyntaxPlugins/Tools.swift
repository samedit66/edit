import PluginAPI

package let syntaxTools = [
  ToolProfile(
    "javascript", markers: ["package.json"], hints: ["jsconfig.json", "tsconfig.json"],
    documentIDs: ["jsx": "javascriptreact"]),
  ToolProfile(
    "typescript", markers: ["package.json"], hints: ["tsconfig.json"],
    documentIDs: ["tsx": "typescriptreact"]),
  ToolProfile("rust", markers: ["Cargo.toml", "rust-project.json"]),
  ToolProfile(
    "swift", markers: ["buildServer.json", "Package.swift"], suffixes: ["xcworkspace", "xcodeproj"]),
  ToolProfile("eiffel", suffixes: ["ecf"], hints: ["build.eant"]),
]
