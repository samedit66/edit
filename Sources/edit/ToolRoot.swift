import Foundation

struct ToolRoot: Sendable, Equatable {
  let package: URL
  let ancestors: [URL]
  let marker: String

  static func find(_ file: URL, workspace: URL, language: String) -> Self {
    let fm = FileManager.default
    var folders: [URL] = []
    var folder = file.deletingLastPathComponent().standardizedFileURL
    while folder.pathComponents.starts(with: workspace.standardizedFileURL.pathComponents) {
      folders.append(folder)
      if folder.path == workspace.path || folder.path == "/"
        || fm.fileExists(atPath: folder.path + "/.git")
      {
        break
      }
      folder.deleteLastPathComponent()
    }
    let markers: [String]
    switch language {
    case "python": markers = ["pyproject.toml", "setup.py", "setup.cfg"]
    case "elixir": markers = ["mix.exs"]
    case "javascript", "typescript": markers = ["package.json"]
    case "swift": markers = ["buildServer.json", "Package.swift"]
    case "rust": markers = ["Cargo.toml", "rust-project.json"]
    default: markers = []
    }
    var weak: (URL, String)?
    for dir in folders {
      if let marker = markers.first(where: { fm.fileExists(atPath: dir.path + "/" + $0) }) {
        if marker == "pyproject.toml", let config = dir.smallText(marker),
          config.contains("[tool."),
          !["[project]", "[build-system]", "[tool.poetry", "[tool.uv.workspace]"].contains(
            where: config.contains)
        {
          if weak == nil { weak = (dir, marker) }
        } else {
          return Self(package: dir, ancestors: folders, marker: marker)
        }
      }
      if language == "eiffel" || language == "swift" {
        let extensions = language == "eiffel" ? ["ecf"] : ["xcworkspace", "xcodeproj"]
        if let match = (try? fm.contentsOfDirectory(atPath: dir.path))?.sorted().first(where: {
          extensions.contains(($0 as NSString).pathExtension)
        }) {
          return Self(package: dir, ancestors: folders, marker: match)
        }
      }
      let hints = [
        "python": [".venv/pyvenv.cfg", "requirements.txt", ".python-version"],
        "eiffel": ["build.eant"], "javascript": ["jsconfig.json", "tsconfig.json"],
        "typescript": ["tsconfig.json"],
      ]
      if weak == nil,
        let hint = hints[language]?.first(where: { fm.fileExists(atPath: dir.path + "/" + $0) })
      {
        weak = (dir, hint)
      }
    }
    return Self(
      package: weak?.0 ?? folders.last ?? workspace, ancestors: folders,
      marker: weak?.1 ?? "Workspace")
  }
  static func documentID(_ language: String, file: URL) -> String {
    switch (language, file.pathExtension.lowercased()) {
    case ("javascript", "jsx"): return "javascriptreact"
    case ("typescript", "tsx"): return "typescriptreact"
    default: return language
    }
  }
}
