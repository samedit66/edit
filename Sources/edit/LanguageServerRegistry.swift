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

  func displayName(_ server: LanguageServerProvider) -> String {
    if builtins.contains(where: {
      $0.languageID == server.languageID && $0.name == server.name && $0.id != server.id
    }) {
      return server.name + " (Custom)"
    }
    return server.name
  }

  func servers(_ language: String) -> [LanguageServerProvider] {
    (builtins + custom).filter { $0.languageID == language }
  }

  func selected(_ language: String, fallback: String?, override: String? = nil)
    -> LanguageServerProvider?
  {
    let id = override ?? preferences.string(forKey: "server.\(language)") ?? fallback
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
    Executable.candidates(name, path: path).first
  }
}
