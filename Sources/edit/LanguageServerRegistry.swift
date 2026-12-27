import Foundation
import PluginAPI

struct LanguageServerRegistry {
  let preferences: UserDefaults
  let builtins: [LanguageServerProvider]

  private var custom: [LanguageServerProvider] {
    get {
      guard let data = preferences.data(forKey: "customServers") else { return [] }
      return (try? PropertyListDecoder().decode([LanguageServerProvider].self, from: data)) ?? []
    }
    nonmutating set {
      preferences.set(try? PropertyListEncoder().encode(newValue), forKey: "customServers")
    }
  }

  func servers(_ language: String) -> [LanguageServerProvider] {
    (builtins + custom).filter { $0.languageID == language }
  }

  func selected(_ language: String, fallback: String?) -> LanguageServerProvider? {
    let id = preferences.string(forKey: "server.\(language)") ?? fallback
    return servers(language).first { $0.id == id }
  }

  func select(_ id: String?, language: String) {
    preferences.set(id ?? "", forKey: "server.\(language)")
  }

  func store(_ server: LanguageServerProvider) {
    custom = custom.filter { $0.id != server.id } + [server]
  }

  func remove(_ server: LanguageServerProvider) {
    custom = custom.filter { $0.id != server.id }
    if preferences.string(forKey: "server.\(server.languageID)") == server.id {
      preferences.removeObject(forKey: "server.\(server.languageID)")
    }
  }

  static func executable(
    _ name: String, path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""
  ) -> URL? {
    func valid(_ file: String) -> Bool {
      var directory: ObjCBool = false
      let fm = FileManager.default
      return fm.fileExists(atPath: file, isDirectory: &directory) && !directory.boolValue
        && fm.isExecutableFile(atPath: file)
    }
    if name.hasPrefix("/") { return valid(name) ? URL(fileURLWithPath: name) : nil }
    guard !name.contains("/") else { return nil }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    let paths =
      path.split(separator: ":").filter { $0.hasPrefix("/") }.map(String.init) + [
        home + "/.local/bin", home + "/.local/share/mise/shims", "/opt/homebrew/bin",
        "/usr/local/bin", "/usr/bin",
      ]
    return paths.map { $0 + "/" + name }.first(where: valid).map { URL(fileURLWithPath: $0) }
  }
}
