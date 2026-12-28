// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "Edit",
  platforms: [.macOS(.v14)],
  targets: [
    .target(name: "PluginAPI"),
    .target(name: "LanguageServer"),
    .testTarget(name: "LanguageServerTests", dependencies: ["LanguageServer"]),
    .target(name: "GitPlugin", dependencies: ["PluginAPI"]),
    .target(name: "ShellPlugin", dependencies: ["PluginAPI"]),
    .target(name: "ElixirPlugin", dependencies: ["PluginAPI"]),
    .target(name: "PythonPlugin", dependencies: ["PluginAPI"]),
    .target(name: "JSONPlugin", dependencies: ["PluginAPI"]),
    .target(name: "TOMLPlugin", dependencies: ["PluginAPI"]),
    .target(name: "HTMLPlugin", dependencies: ["PluginAPI"]),
    .target(name: "MarkdownPlugin", dependencies: ["PluginAPI", "HTMLPlugin"]),
    .executableTarget(
      name: "edit",
      dependencies: [
        "LanguageServer", "JSONPlugin", "TOMLPlugin", "HTMLPlugin",
        "PluginAPI", "GitPlugin", "MarkdownPlugin", "PythonPlugin", "ElixirPlugin", "ShellPlugin",
      ],
      resources: [.copy("Fonts"), .copy("Icons"), .copy("Plugins")]),
    .testTarget(
      name: "EditTests",
      dependencies: [
        "edit", "PluginAPI", "GitPlugin", "MarkdownPlugin", "PythonPlugin", "ElixirPlugin",
        "ShellPlugin", "LanguageServer", "JSONPlugin", "TOMLPlugin", "HTMLPlugin",
      ]),
  ]
)
