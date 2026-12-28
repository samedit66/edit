import Foundation

struct Format: Decodable {
  struct Files: Decodable { let extensions: [String]? }
  let name: String
  let files: Files
  let editor: String?
  let viewer: String?
}

// Keep the package independent of the apps installed on the build machine.
// In particular, .ts and .mts can resolve to video and .exs to a Logic instrument.
let knownTypes = [
  "bash": "public.bash-script", "bmp": "com.microsoft.bmp", "css": "public.css",
  "diff": "public.patch-file", "patch": "public.patch-file", "gif": "com.compuserve.gif",
  "heic": "public.heic", "heif": "public.heif", "avif": "public.avif",
  "htm": "public.html", "html": "public.html", "icns": "com.apple.icns",
  "ico": "com.microsoft.ico", "jpg": "public.jpeg", "jpeg": "public.jpeg",
  "js": "com.netscape.javascript-source", "mjs": "com.netscape.javascript-source",
  "json": "public.json", "md": "public.markdown", "markdown": "public.markdown",
  "plist": "com.apple.property-list", "png": "public.png", "py": "public.python-script",
  "sh": "public.shell-script", "sql": "org.iso.sql", "svg": "public.svg-image",
  "swift": "public.swift-source", "tif": "public.tiff", "tiff": "public.tiff",
  "toml": "public.toml", "txt": "public.plain-text", "webp": "org.webmproject.webp",
  "xml": "public.xml", "yaml": "public.yaml", "yml": "public.yaml", "zsh": "public.zsh-script",
]

let contents = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let plist = contents.appendingPathComponent("Info.plist")
var info =
  try PropertyListSerialization.propertyList(
    from: Data(contentsOf: plist), format: nil) as! [String: Any]
var editors: Set<String> = ["public.text"]
var viewers: Set<String> = []
var imports: [[String: Any]] = []
let plugins = try FileManager.default.contentsOfDirectory(
  at: contents.appendingPathComponent("Resources/Plugins"),
  includingPropertiesForKeys: [.isDirectoryKey],
  options: .skipsHiddenFiles)
for folder in plugins.sorted(by: { $0.path < $1.path }) where folder.hasDirectoryPath {
  let manifest = folder.appendingPathComponent("manifest.json")
  let format = try JSONDecoder().decode(Format.self, from: Data(contentsOf: manifest))
  precondition((format.editor != nil) != (format.viewer != nil), manifest.path)
  for ext in format.files.extensions ?? [] {
    let type: String
    if let known = knownTypes[ext] {
      type = known
    } else {
      let suffix = ext.replacingOccurrences(of: "_", with: ".u")
        .replacingOccurrences(of: "+", with: ".p")
      type = "local.edit.imported." + suffix
      let parent = format.viewer == "image.viewer" ? "public.image" : "public.data"
      imports.append([
        "UTTypeIdentifier": type,
        "UTTypeDescription": format.name,
        "UTTypeConformsTo": [format.editor != nil ? "public.plain-text" : parent],
        "UTTypeTagSpecification": ["public.filename-extension": [ext]],
      ])
    }
    if format.editor != nil {
      editors.insert(type)
      if ext == "ts" || ext == "tsx" { editors.insert("com.microsoft.typescript") }
      if ext == "md" || ext == "markdown" { editors.insert("net.daringfireball.markdown") }
    } else {
      viewers.insert(type)
    }
  }
}

func document(_ role: String, _ types: Set<String>) -> [String: Any] {
  [
    "CFBundleTypeRole": role, "LSHandlerRank": "Alternate",
    "LSItemContentTypes": types.sorted(),
  ]
}

info["CFBundleDocumentTypes"] = [document("Editor", editors), document("Viewer", viewers)]
info["UTImportedTypeDeclarations"] = imports
try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
  .write(to: plist, options: .atomic)
