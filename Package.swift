// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "edit",
  platforms: [.macOS(.v14)],
  dependencies: [.package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.9.0")],
  targets: [
    .target(name: "PluginAPI"),
    .target(name: "LanguageServer"),
    .testTarget(name: "LanguageServerTests", dependencies: ["LanguageServer"]),
    .target(name: "SyntaxPlugins", dependencies: ["PluginAPI"]),
    .target(name: "GitPlugin", dependencies: ["PluginAPI"]),
    .target(name: "ShellPlugin", dependencies: ["PluginAPI"]),
    .target(name: "ElixirPlugin", dependencies: ["PluginAPI"]),
    .target(name: "PythonPlugin", dependencies: ["PluginAPI"]),
    .target(name: "JSONPlugin", dependencies: ["PluginAPI"]),
    .target(name: "TOMLPlugin", dependencies: ["PluginAPI"]),
    .target(name: "HTMLPlugin", dependencies: ["PluginAPI"]),
    .target(name: "ImagePlugin", dependencies: ["PluginAPI"]),
    .target(
      name: "MarkdownPlugin",
      dependencies: [
        "PluginAPI",
        .product(name: "cmark-gfm", package: "swift-cmark"),
        .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
      ], resources: [.process("Resources")]),
    .executableTarget(
      name: "edit",
      dependencies: [
        "LanguageServer", "SyntaxPlugins", "JSONPlugin", "TOMLPlugin", "HTMLPlugin", "ImagePlugin",
        "PluginAPI", "GitPlugin", "MarkdownPlugin", "PythonPlugin", "ElixirPlugin", "ShellPlugin",
      ],
      resources: [
        .copy("../../VERSION"), .copy("caret.icns"), .copy("Fonts"), .copy("Icons"),
        .copy("Plugins"),
      ]),
    .testTarget(
      name: "EditTests",
      dependencies: [
        "edit", "PluginAPI", "GitPlugin", "MarkdownPlugin", "PythonPlugin", "ElixirPlugin",
        "ShellPlugin", "LanguageServer", "JSONPlugin", "TOMLPlugin", "HTMLPlugin", "ImagePlugin",
      ]),
  ]
)
