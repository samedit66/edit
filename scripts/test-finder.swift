import AppKit
import CoreServices
import UniformTypeIdentifiers

let workspace = NSWorkspace.shared
let manager = FileManager.default
let args = CommandLine.arguments
guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
  args.count == 4
else { exit(2) }

let folder = URL(fileURLWithPath: args[2], isDirectory: true)
let snapshot = folder.appendingPathComponent("before.json")
let bundleID = "local.edit.texteditor"
let code = "com.microsoft.VSCode"

func handler(_ url: URL) -> String {
  guard let app = workspace.urlForApplication(toOpen: url) else { return "—" }
  return Bundle(url: app)?.bundleIdentifier ?? app.path
}

func file(_ ext: String) -> URL { folder.appendingPathComponent("sample." + ext) }

func prepare() throws {
  guard workspace.urlForApplication(withBundleIdentifier: bundleID) == nil else {
    print("Unexpected existing installation of edit")
    exit(2)
  }
  let explicit = ["txt", "swift", "json"]
  if args[3] == "explicit" {
    for ext in explicit {
      let type = UTType(filenameExtension: ext)!
      let status = LSSetDefaultRoleHandlerForContentType(
        type.identifier as CFString, .all, code as CFString)
      guard status == noErr else {
        print("Cannot set fixture default for .\(ext) (\(status))")
        exit(2)
      }
    }
  }

  let plugins = URL(fileURLWithPath: "Sources/edit/Plugins", isDirectory: true)
  var before: [String: String] = [:]
  for plugin in try manager.contentsOfDirectory(
    at: plugins, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles
  ) where plugin.hasDirectoryPath {
    let data = try Data(contentsOf: plugin.appendingPathComponent("manifest.json"))
    let manifest = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let files = manifest["files"] as! [String: [String]]
    for ext in files["extensions"] ?? [] {
      let url = file(ext)
      // Launch Services needs an existing file. No application decodes its contents.
      try Data().write(to: url, options: .withoutOverwriting)
      before[ext] = handler(url)
    }
  }
  guard !before.isEmpty else { exit(2) }
  if args[3] == "explicit" {
    for ext in explicit where before[ext] != code {
      print("Unexpected fixture default for .\(ext): \(before[ext] ?? "missing")")
      exit(2)
    }
  }
  print("Recorded \(before.count) extensions")
  try JSONEncoder().encode(before).write(to: snapshot)
}

func verify() throws {
  let before = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: snapshot))
  var missing = 0
  var changed = 0
  var assigned = 0
  print("## Finder · \(args[3])\n")
  print("| Extension | Before | After | Open With | Result |")
  print("| --- | --- | --- | --- | --- |")
  for (ext, original) in before.sorted(by: { $0.key < $1.key }) {
    let url = file(ext)
    let available = workspace.urlsForApplications(toOpen: url).contains {
      $0.path == "/Applications/edit.app" && Bundle(url: $0)?.bundleIdentifier == bundleID
    }
    let current = handler(url)
    let replaced = original != "—" && original != current
    if !available { missing += 1 }
    if replaced { changed += 1 }
    if original == "—" && original != current { assigned += 1 }
    let result = available && !replaced ? "PASS" : "FAIL"
    print("| .\(ext) | \(original) | \(current) | \(available ? "yes" : "no") | \(result) |")
  }
  print(
    "\nChecked \(before.count) extensions, \(missing) missing handlers, \(changed) changed defaults, \(assigned) newly assigned defaults."
  )
  if missing + changed > 0 { exit(1) }
}

if args[1] == "before" { try prepare() } else { try verify() }
