import Foundation
import PluginAPI

package let syntaxTools = [
  nodeTools("javascript"), nodeTools("typescript"), rustTools, swiftTools, eiffelTools,
]

private func nodeTools(_ language: String) -> ToolProfile {
  let js = language == "javascript"
  return ToolProfile(
    language, markers: ["package.json"],
    hints: js ? ["jsconfig.json", "tsconfig.json"] : ["tsconfig.json"],
    watched: [
      "node_modules/.bin", "node_modules/typescript/lib/tsserver.js", "pnpm-workspace.yaml",
      ".nvmrc", ".node-version", "biome.json", ".prettierrc",
    ], documentIDs: js ? ["jsx": "javascriptreact"] : ["tsx": "typescriptreact"],
    server: .init(
      id: language + ".tsls", name: "TypeScript Language Server", languageID: language,
      executable: "typescript-language-server", arguments: ["--stdio"]),
    formatters: [
      .init(
        id: "prettier", name: "Prettier", language: language, executable: "prettier",
        arguments: ["--stdin-filepath", "{file}"]),
      .init(
        id: "biome", name: "Biome", language: language, executable: "biome",
        arguments: ["format", "--stdin-file-path", "{file}"]),
    ], automatic: ["prettier", "biome"], prepare: { $0.nodeGroup() },
    configure: { context in
      for name in ["node", "tsc", "typescript-language-server", "prettier", "biome"] {
        context.versionArguments[name] = ["--version"]
      }
      context.nodeInstallation()
      let folders = context.folders.filter {
        $0.pathComponents.starts(with: context.root.pathComponents)
      }
      let bins = folders.map { $0.appendingPathComponent("node_modules/.bin") }.filter {
        $0.isInside(folders.last ?? context.root) && FileManager.default.fileExists(atPath: $0.path)
      }
      context.prioritize(bins.map(\.path))
      for name in ["tsc", "eslint", "npm", "pnpm", "yarn", "bun"] {
        context.discover(name, pin: context.pins[name])
      }
      let sdk = folders.map { $0.appendingPathComponent("node_modules/typescript/lib/tsserver.js") }
        .filter {
          $0.isInside(folders.last ?? context.root)
            && FileManager.default.fileExists(atPath: $0.path)
        }.map(\.path)
      context.fileChoice("TypeScript SDK", candidates: sdk)
      if let path = context.paths["TypeScript SDK"] {
        context.serverOptions[language + ".tsls"] = try? JSONSerialization.data(withJSONObject: [
          "tsserver": ["path": path]
        ])
      }
      for folder in folders {
        if context.preferredFormatter == nil {
          if [
            ".prettierrc", ".prettierrc.json", ".prettierrc.js", "prettier.config.js",
            "prettier.config.mjs",
          ].contains(where: { FileManager.default.fileExists(atPath: folder.path + "/" + $0) }) {
            context.preferredFormatter = "prettier"
          } else if ["biome.json", "biome.jsonc"].contains(where: {
            FileManager.default.fileExists(atPath: folder.path + "/" + $0)
          }) {
            context.preferredFormatter = "biome"
          }
        }
        if let data = folder.smallText("package.json"),
          let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any],
          let manager = json["packageManager"] as? String
        {
          context.notes.append("Package manager · " + String(manager.prefix(64)))
          break
        }
        let locks = [
          "package-lock.json": "npm", "npm-shrinkwrap.json": "npm", "pnpm-lock.yaml": "pnpm",
          "bun.lock": "bun", "bun.lockb": "bun", "yarn.lock": "yarn",
        ]
        let managers = Set(
          locks.compactMap {
            FileManager.default.fileExists(atPath: folder.path + "/" + $0.key) ? $0.value : nil
          })
        if !managers.isEmpty {
          context.notes.append("Lockfile · " + managers.sorted().joined(separator: ", "))
          break
        }
      }
    })
}

private let swiftTools = ToolProfile(
  "swift", markers: ["buildServer.json", "Package.swift"], suffixes: ["xcworkspace", "xcodeproj"],
  watched: [".swift-format"],
  server: .init(
    id: "swift.sourcekit", name: "SourceKit-LSP", languageID: "swift", executable: "sourcekit-lsp",
    arguments: []),
  formatters: [
    .init(
      id: "swift-format", name: "swift-format", language: "swift", executable: "swift-format",
      arguments: ["format", "--assume-filename", "{file}", "-"])
  ], automatic: ["swift-format"],
  configure: { context in
    context.versionArguments = ["swift": ["--version"], "swift-format": ["--version"]]
    context.swiftInstallation()
    context.discover("swiftc", pin: context.pins["swiftc"])
    if let folder = context.detected?.ancestors.first(where: {
      $0.smallText(".swift-format") != nil
    }) {
      context.arguments["swift-format"] = [
        "format", "--configuration", folder.path + "/.swift-format", "--assume-filename", "{file}",
        "-",
      ]
    }
    if context.root.smallText("Package.swift") == nil
      && context.root.smallText("buildServer.json") == nil
    {
      context.notes.append("Limited indexing without SwiftPM or a build server")
    }
  })

private let rustTools = ToolProfile(
  "rust", markers: ["Cargo.toml", "rust-project.json"],
  watched: ["rust-toolchain.toml", "rust-toolchain", "Cargo.lock"],
  server: .init(
    id: "rust.analyzer", name: "rust-analyzer", languageID: "rust", executable: "rust-analyzer",
    arguments: []),
  formatters: [
    .init(
      id: "rustfmt", name: "rustfmt", language: "rust", executable: "rustfmt",
      arguments: ["--emit", "stdout"])
  ], automatic: ["rustfmt"],
  prepare: { context in
    if context.detected?.marker == "Workspace" {
      context.detachedFiles = DetachedFiles(
        section: "rust-analyzer", reload: "rust-analyzer/reloadWorkspace")
    }
    var source = context.root.smallText("Cargo.toml")
    if let workspace = context.group(file: "Cargo.toml", section: "workspace") {
      context.root = workspace
      if source?.contains("edition.workspace") == true,
        let data = workspace.smallText("Cargo.toml"), data.contains("[workspace.package]")
      {
        source =
          "\n"
          + data.components(separatedBy: "[workspace.package]")[1].components(separatedBy: "\n[")[0]
      }
    }
    if let manifest = source,
      let edition = manifest.firstMatch(of: /[\n\r]\s*edition\s*=\s*["'](2015|2018|2021|2024)["']/)
    {
      context.arguments["rustfmt"] = ["--emit", "stdout", "--edition", String(edition.1)]
    } else {
      context.unavailable.insert("rustfmt")
      context.notes.append("Unknown edition · use server formatting")
    }
  },
  configure: { context in
    for name in ["rustc", "cargo", "rustfmt", "rust-analyzer"] {
      context.versionArguments[name] = ["--version"]
    }
    context.rustInstallation()
  })
