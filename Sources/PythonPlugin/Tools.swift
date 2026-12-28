import Foundation
import PluginAPI

extension ToolContext {
  static func interpreter(in folder: URL) -> String? {
    guard folder.smallText("pyvenv.cfg") != nil else { return nil }
    for name in ["python", "python3"] {
      let path = folder.appendingPathComponent("bin/" + name).path
      if !Executable.candidates(path).isEmpty { return path }
    }
    return nil
  }
  package mutating func python(pin: String?) {
    let package = pins["root"] == nil ? detected?.package ?? root : root
    let active = managed ? nil : environment.removeValue(forKey: "VIRTUAL_ENV")
    if let active {
      environment["PATH"] = environment["PATH"]?.components(separatedBy: ":").filter {
        $0 != active + "/bin"
      }.joined(separator: ":")
    }
    var folders = [package.appendingPathComponent(".venv")]
    if package != root { folders.append(root.appendingPathComponent(".venv")) }
    folders += ["venv", "env", ".env"].map { package.appendingPathComponent($0) }
    if let active, URL(fileURLWithPath: active).isInside(root) {
      folders.append(URL(fileURLWithPath: active))
    }
    let local = folders.filter { $0.isInside(root) }.compactMap(Self.interpreter)
    let bins =
      managed
      ? []
      : installs(
        [
          home("PYENV_ROOT", ".pyenv") + "/versions",
          home("UV_PYTHON_INSTALL_DIR", ".local/share/uv/python"),
          "/Library/Frameworks/Python.framework/Versions",
          NSHomeDirectory() + "/Library/Frameworks/Python.framework/Versions",
        ])
    let system = installed(
      "python3", bins: bins, request: managed ? nil : version(files: [".python-version"]),
      aliases: ["python"])
    choosePython(local + system, pin: pin)
    guard let path = paths["python"], !Executable.candidates(path).isEmpty else { return }
    let bin = URL(fileURLWithPath: path).deletingLastPathComponent()
    let prefix = bin.deletingLastPathComponent()
    prioritize([bin.path])
    if prefix.smallText("pyvenv.cfg") != nil {
      environment["VIRTUAL_ENV"] = prefix.path
      environment.removeValue(forKey: "PYTHONHOME")
    }
  }
}

extension CLIFormatter {
  static let python: [Self] = [
    Self(
      id: "ruff", name: "Ruff", language: "python", executable: "ruff",
      arguments: ["format", "--stdin-filename", "{file}", "-"],
      selectionArguments: [
        "format", "--stdin-filename", "{file}", "--range",
        "{startLine}:{startColumn}-{endLine}:{endColumn}", "-",
      ]),
    Self(
      id: "black", name: "Black", language: "python", executable: "black",
      arguments: ["--quiet", "--stdin-filename", "{file}", "-"],
      selectionArguments: [
        "--quiet", "--stdin-filename", "{file}", "--line-ranges={startLine}-{lastLine}", "-",
      ]),
    Self(
      id: "blue", name: "Blue", language: "python", executable: "blue",
      arguments: ["--quiet", "-"], selectionArguments: []),
  ]
}

package let pythonTools = ToolProfile(
  "python", markers: ["pyproject.toml", "setup.py", "setup.cfg"],
  hints: [".venv/pyvenv.cfg", "requirements.txt", ".python-version"],
  watched: [".venv/bin", "venv/bin", ".env/bin", "env/bin", "ty.toml", "uv.lock"],
  implementationSources: ["py", "pyw"], server: pythonServer,
  formatters: CLIFormatter.python, automatic: ["ruff"],
  weak: { dir, marker in
    guard marker == "pyproject.toml", let config = dir.smallText(marker) else { return false }
    return config.contains("[tool.")
      && !["[project]", "[build-system]", "[tool.poetry", "[tool.uv.workspace]"].contains(
        where: config.contains)
  }, environmentFolder: "python", interpreter: ToolContext.interpreter,
  prepare: { context in
    if let shared = context.group(file: "pyproject.toml", section: "tool.uv.workspace") {
      context.root = shared
    }
  },
  configure: { context in
    for name in ["ty", "ruff", "black", "python", "uv"] {
      context.versionArguments[name] = ["--version"]
    }
    context.python(pin: context.pins["python"])
    context.discover("uv", pin: context.pins["uv"])
    var options: [String: Any] = ["diagnosticMode": "workspace"]
    if context.pins["python"] == nil
      && (context.root.smallText("ty.toml") != nil
        || context.root.smallText("pyproject.toml")?.contains("[tool.ty") == true)
    {
      context.notes.append("Environment managed by ty")
    } else if let path = context.paths["python"] {
      if Executable.candidates(path).isEmpty { context.blocked = "Missing Python · " + path }
      options["configuration"] = ["environment": ["python": path]]
    }
    context.serverOptions[tyServer.id] = try? JSONSerialization.data(
      withJSONObject: options, options: .sortedKeys)
  })
