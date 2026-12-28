import Foundation
import PluginAPI

extension ToolContext {
  mutating func nodeInstallation() {
    if managed {
      use("node")
      return
    }
    let nvm = home("NVM_DIR", ".nvm") + "/versions/node"
    let volta = home("VOLTA_HOME", ".volta") + "/tools/image/node"
    let fnm = home("FNM_DIR", ".local/share/fnm") + "/node-versions"
    var bins = installs([nvm, volta])
    bins += installs([fnm], suffix: "/installation/bin")
    var request = version(files: [".nvmrc", ".node-version"])
    if request == nil, let data = root.smallText("package.json"),
      let json = try? JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any]
    {
      request = (json["volta"] as? [String: Any])?["node"] as? String
    }
    let nodes = installed("node", bins: bins, request: request)
    use("node", candidates: nodes)
  }
  mutating func swiftInstallation() {
    if managed {
      use("swift")
      return
    }
    let developer =
      environment["DEVELOPER_DIR"]
      ?? URL(fileURLWithPath: "/var/db/xcode_select_link").resolvingSymlinksInPath().path
    let locations = [
      developer + "/Toolchains/XcodeDefault.xctoolchain/usr/bin",
      "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin",
      developer + "/usr/bin",
    ]
    let bins =
      locations
      + installs(
        [
          NSHomeDirectory() + "/Library/Developer/Toolchains", "/Library/Developer/Toolchains",
        ], suffix: "/usr/bin")
    let candidates = installed("swift", bins: bins)
    use("swift", candidates: candidates.filter { $0 != "/usr/bin/swift" } + candidates)
    if let swift = paths["swift"], swift.contains("/Contents/Developer/Toolchains/") {
      environment["DEVELOPER_DIR"] = swift.components(separatedBy: "/Toolchains/")[0]
    }
  }

  mutating func rustInstallation() {
    environment["RUSTUP_AUTO_INSTALL"] = "0"
    if managed {
      use("rustc")
      for name in ["rust-analyzer", "rustfmt", "cargo", "cargo-clippy"] {
        discover(name, pin: pins[name])
      }
      return
    }
    let rustup = home("RUSTUP_HOME", ".rustup")
    let cargo = home("CARGO_HOME", ".cargo") + "/bin"
    let bins = installs([rustup + "/toolchains"])
    var requested = environment["RUSTUP_TOOLCHAIN"]
    for folder in folders where requested == nil {
      if let config = folder.smallText("rust-toolchain.toml") ?? folder.smallText("rust-toolchain")
      {
        if let match = config.firstMatch(of: /channel\s*=\s*["']([^"']+)["']/) {
          requested = String(match.1)
        } else if !config.contains("[") {
          requested = config.trimmingCharacters(in: .whitespacesAndNewlines)
        }
      }
    }
    if requested == nil, let config = URL(fileURLWithPath: rustup).smallText("settings.toml"),
      let found = config.firstMatch(of: /default_toolchain\s*=\s*"([^"]+)"/)
    {
      requested = String(found.1)
    }
    let preferred = bins.filter { bin in
      guard let requested else { return false }
      return bin.contains("/" + requested + "/") || bin.contains("/" + requested + "-")
    }
    if let requested, preferred.isEmpty && pins["rustc"] == nil {
      blocked = "Missing Rust toolchain · " + String(requested.prefix(64))
      unavailable.insert("rustfmt")
    }
    let compilers = installed("rustc", bins: preferred + bins)
    let explicit = preferred.compactMap { Executable.candidates($0 + "/rustc").first?.path }
    use("rustc", candidates: explicit + compilers)
    for command in ["rust-analyzer", "rustfmt", "cargo", "cargo-clippy"] {
      let candidates = Executable.candidates(command, path: environment["PATH"] ?? "").map(\.path)
        .filter { !$0.hasPrefix(cargo + "/") && !$0.hasPrefix(NSHomeDirectory() + "/.cargo/bin/") }
      select(command, from: candidates, pin: pins[command])
      if paths[command] == nil {
        unavailable.insert(command)
        if command == "rust-analyzer" { notes.append("Missing component · rust-analyzer") }
      }
    }
  }
}
extension ToolContext {
  mutating func nodeGroup() {
    for parent in parents {
      var patterns: [String] = []
      if let source = parent.smallText("package.json"),
        let json = try? JSONSerialization.jsonObject(with: Data(source.utf8)) as? [String: Any]
      {
        patterns =
          json["workspaces"] as? [String] ?? (json["workspaces"] as? [String: Any])?["packages"]
          as? [String] ?? []
      }
      if let data = parent.smallText("pnpm-workspace.yaml") {
        var packages = false
        for line in data.components(separatedBy: .newlines) {
          let value = line.trimmingCharacters(in: .whitespaces)
          if value.isEmpty || value.hasPrefix("#") { continue }
          if value == "packages:" {
            packages = true
            continue
          }
          if packages {
            guard value.hasPrefix("- ") else { break }
            patterns.append(
              String(value.dropFirst(2)).trimmingCharacters(in: CharacterSet(charactersIn: " '\"")))
          }
        }
      }
      if !patterns.isEmpty {
        let excluded = patterns.filter { $0.hasPrefix("!") }.map { String($0.dropFirst()) }
        if belongs(to: parent, include: patterns, exclude: excluded) { root = parent }
        return
      }
    }
  }
}
