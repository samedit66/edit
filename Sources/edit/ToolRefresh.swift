import Foundation
import PluginAPI

struct ToolSnapshot: Sendable, Hashable {
  struct Inputs: Sendable, Hashable {
    let paths: [String]
    let stamp: Int

    init(_ paths: [String]) {
      self.paths = paths
      stamp = ToolSnapshot.fingerprint(paths)
    }

    var changed: Bool { ToolSnapshot.fingerprint(paths) != stamp }
  }

  let hasManagerConfig: Bool
  private let tools: Inputs
  private let environment: Inputs?

  var changed: Bool { tools.changed || environment?.changed == true }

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
  init(_ context: ToolContext, profile: ToolProfile, environment: ProjectEnvironment?) {
    // Keep the pre-launch snapshot. An install can finish while mise is running.
    self.environment = environment?.inputs
    hasManagerConfig = context.folders.contains { folder in
      (ProjectEnvironment.miseFiles + [".tool-versions"]).contains {
        FileManager.default.fileExists(atPath: folder.path + "/" + $0)
      }
    }
    let names =
      profile.markers + profile.hints + profile.watched + ProjectEnvironment.watched
    var paths = Set(context.folders.flatMap { folder in names.map { folder.path + "/" + $0 } })
    if context.environmentError != nil {
      // asdf creates this directory on the first install.
      paths.insert(context.home("ASDF_DATA_DIR", ".asdf") + "/shims")
    }
    if let environment { paths.subtract(environment.inputs.paths) }
    for path in context.paths.values {
      paths.insert(path)
      paths.insert(URL(fileURLWithPath: path).resolvingSymlinksInPath().path)
    }
    if !profile.suffixes.isEmpty { paths.insert(context.root.path) }
    tools = Inputs(paths.sorted())
  }
}

extension Workspace {
  func checkTools() {
    guard toolTask == nil, let snapshot = toolSnapshot, let file = document?.url else { return }
    let folder = root
    let expected = trust.identity
    toolTask = Task { [weak self] in
      let (changed, identity) = await Task.detached(priority: .utility) {
        (snapshot.changed, ProjectIdentity(folder))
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
    objectWillChange.send()
    let permit = toolPermit
    let cached = projectEnvironment
    let workspace = root
    let language = settings.language
    let profile = ToolProfile.builtin(language)
    let servers = languageService.servers.map(\.executable)
    let names = servers + profile.formatters.map(\.executable)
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
      input = await Task.detached { [input] in
        var context = input
        profile.prepare(&context)
        return context
      }.value
      guard !Task.isCancelled else { return }
      var resolved: ProjectEnvironment?
      if let permit {
        do {
          let base = try await EnvironmentProcess.shell.variables()
          try Task.checkCancellation()
          input.environment = Executable.environment(base, extra: settings.extra)
          let result = try await ProjectEnvironment.resolve(input, permit: permit, cached: cached)
          resolved = result
          // A shim can select a new runtime without changing its path or PATH.
          if result.source != .shell { input.environmentStamp = result.inputs.stamp }
          input.environmentSource = result.source.rawValue
          input.environment = result.variables
        } catch {
          input.environmentSource = "Unavailable"
          input.environmentError =
            (error as? EnvironmentFailure)?.message ?? "Could not load project environment"
        }
      } else {
        input.environmentSource = "Restricted"
      }
      guard !Task.isCancelled else { return }
      let (context, snapshot) = await Task.detached(priority: .userInitiated) { [input, resolved] in
        var context = input
        profile.configure(&context)
        if let pin = input.pins["root"], choice == nil {
          context.blocked = "Root unavailable · " + pin
        }
        for name in names where !name.contains("/") && context.choices[name] == nil {
          context.discover(name, pin: context.pins[name])
        }
        context.environmentWarning = resolved?.warning(for: context)
        for name in servers {
          guard let path = context.paths[name] else { continue }
          context.serverStamps[name] = ToolSnapshot.fingerprint([
            path, URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
          ])
        }
        return (context, ToolSnapshot(context, profile: profile, environment: resolved))
      }.value
      guard !Task.isCancelled, let self, self.document?.url == file, self.root == workspace else {
        return
      }
      let previous = self.tools
      self.projectEnvironment = resolved
      self.tools = context
      self.toolTask = nil
      self.toolSnapshot = snapshot
      self.toolsCheckedAt = .now
      self.languageService.toolsReady(previous: previous)
      self.objectWillChange.send()
    }
  }
}
