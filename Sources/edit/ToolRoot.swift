import Foundation
import PluginAPI

extension ToolRoot {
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
    let profile = ToolProfile.builtin(language)
    let markers = profile.markers
    let extensions = profile.suffixes
    var weak: (URL, String)?
    for dir in folders {
      if let marker = markers.first(where: { fm.fileExists(atPath: dir.path + "/" + $0) }) {
        if profile.weak(dir, marker) {
          if weak == nil { weak = (dir, marker) }
        } else {
          return Self(package: dir, ancestors: folders, marker: marker)
        }
      }
      if !extensions.isEmpty {
        if let match = (try? fm.contentsOfDirectory(atPath: dir.path))?.sorted().first(where: {
          extensions.contains(($0 as NSString).pathExtension)
        }) {
          return Self(package: dir, ancestors: folders, marker: match)
        }
      }
      if weak == nil,
        let hint = profile.hints.first(where: { fm.fileExists(atPath: dir.path + "/" + $0) })
      {
        weak = (dir, hint)
      }
    }
    return Self(
      package: weak?.0 ?? folders.last ?? workspace, ancestors: folders,
      marker: weak?.1 ?? "Workspace")
  }
  static func documentID(_ language: String, file: URL) -> String {
    ToolProfile.builtin(language).documentIDs[file.pathExtension.lowercased()] ?? language
  }
}
