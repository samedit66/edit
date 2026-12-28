import Foundation
import PluginAPI

struct ToolSnapshot: Sendable {
  let files: [String]
  let stamp: Int
  static func fingerprint(_ files: [String]) -> Int {
    var hash = Hasher()
    for path in files {
      if let attrs = try? FileManager.default.attributesOfItem(atPath: path) {
        hash.combine(path)
        hash.combine(attrs[.modificationDate] as? Date)
        hash.combine(attrs[.systemFileNumber] as? UInt64)
        hash.combine(attrs[.posixPermissions] as? Int)
      }
    }
    return hash.finalize()
  }
  init(_ context: ToolContext, profile: ToolProfile) {
    let names =
      profile.markers + profile.hints + profile.watched + [
        ".tool-versions", "mise.toml", ".mise.toml",
      ]
    var paths = Set(context.folders.flatMap { folder in names.map { folder.path + "/" + $0 } })
    for path in context.paths.values {
      paths.insert(path)
      paths.insert(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
    }
    if !profile.suffixes.isEmpty { paths.insert(context.root.path) }
    files = paths.sorted()
    stamp = Self.fingerprint(files)
  }
}

extension Workspace {
  func checkTools() {
    guard toolTask == nil, let snapshot = toolSnapshot, let file = document?.url else { return }
    let folder = root
    let expected = trust.identity
    toolTask = Task { [weak self] in
      let (changed, identity) = await Task.detached(priority: .utility) {
        (ToolSnapshot.fingerprint(snapshot.files) != snapshot.stamp, ProjectIdentity(folder))
      }.value
      guard let self, !Task.isCancelled, self.document?.url == file else { return }
      self.toolTask = nil
      if expected != identity {
        self.trust.open(folder)
        self.languageService.reset()
        self.bindServer()
      } else if changed {
        self.refreshTools()
      }
    }
  }

  func refreshTools() {
    toolTask?.cancel()
    toolTask = nil
    toolSnapshot = nil
    guard var settings = toolSettings, let file = document?.url, file.isInside(root) else {
      tools = nil
      return
    }
    let workspace = root
    let language = settings.language
    let profile = ToolProfile.builtin(language)
    let names = languageService.servers.map(\.executable) + profile.formatters.map(\.executable)
    toolTask = Task { [weak self] in
      let detected = await Task.detached(priority: .userInitiated) {
        ToolRoot.find(file, workspace: workspace, language: language)
      }.value
      guard !Task.isCancelled else { return }
      settings.folder = detected.package
      let choice = detected.ancestors.first { $0.path == settings.path("root") }
      var input = ToolContext(
        root: choice ?? detected.package, detected: detected,
        environment: Executable.environment(extra: settings.extra))
      for key in Set(settings.stored(workspace).keys).union(settings.stored(detected.package).keys)
      {
        input.pins[key] = settings.path(key)
        input.settings[key] = settings[key]
      }
      let (context, snapshot) = await Task.detached(priority: .userInitiated) { [input] in
        var context = input
        profile.configure(&context)
        if let pin = input.pins["root"], choice == nil {
          context.blocked = "Root unavailable · " + pin
        }
        for name in names where !name.contains("/") && context.choices[name] == nil {
          context.discover(name, pin: context.pins[name])
        }
        if let name = profile.server?.executable, let path = context.paths[name] {
          context.serverStamp = ToolSnapshot.fingerprint([
            path, URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
          ])
        }
        return (context, ToolSnapshot(context, profile: profile))
      }.value
      guard !Task.isCancelled, let self, self.document?.url == file, self.root == workspace else {
        return
      }
      let previous = self.tools
      self.tools = context
      self.toolTask = nil
      self.toolSnapshot = snapshot
      self.languageService.toolsReady(previous: previous)
      self.objectWillChange.send()
    }
  }
}
