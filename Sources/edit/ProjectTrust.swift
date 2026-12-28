import Foundation
import LanguageServer

struct ProjectIdentity: Equatable, Sendable {
  let path: String
  let key: String

  init?(_ root: URL) {
    path = root.standardizedFileURL.resolvingSymlinksInPath().path
    guard let info = try? FileManager.default.attributesOfItem(atPath: path),
      info[.type] as? FileAttributeType == .typeDirectory,
      let volume = info[.systemNumber], let inode = info[.systemFileNumber],
      let created = info[.creationDate] as? Date
    else { return nil }
    key = "\(volume):\(inode):\(created.timeIntervalSince1970)"
  }

  var remember: Bool {
    ![
      "/", "/private/tmp", "/Users", NSHomeDirectory(),
      FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path,
    ].contains(path)
  }
}

@MainActor final class ProjectTrust {
  static let revoked = Notification.Name("Edit.projectRevoked")
  private let preferences: UserDefaults
  private(set) var identity: ProjectIdentity?
  private(set) var permit: ProcessPermit?
  var asked = false
  var records: [String: String] {
    get { preferences.dictionary(forKey: "trustedFolders") as? [String: String] ?? [:] }
    set { preferences.set(newValue, forKey: "trustedFolders") }
  }

  init(_ preferences: UserDefaults) { self.preferences = preferences }
  func open(_ root: URL) {
    permit?.revoke()
    permit = nil
    asked = false
    identity = ProjectIdentity(root)
    if let identity, identity.remember, records[identity.path] == identity.key { grant(root) }
  }
  func grant(_ root: URL, remember: Bool = false) {
    guard let identity, identity == ProjectIdentity(root) else { return }
    asked = true
    if remember && identity.remember { records[identity.path] = identity.key }
    if permit == nil { permit = ProcessPermit { ProjectIdentity(root) == identity } }
  }
  func stop() {
    permit?.revoke()
    permit = nil
    asked = true
  }
  func forget(_ path: String) {
    records.removeValue(forKey: path)
    NotificationCenter.default.post(name: Self.revoked, object: path)
  }
}

extension Workspace {
  var shouldOfferTrust: Bool {
    guard !trust.asked, !isDraft, let tools, let language = languageService.language else {
      return false
    }
    if let provider = languageService.registry.selected(
      language, fallback: self.language?.manifest.languageServer?.default,
      override: toolSettings?["server"]), tools.blocked == nil,
      !tools.unavailable.contains(provider.executable),
      !Executable.candidates(tools.command(provider.executable)).isEmpty
        || toolSnapshot?.hasManagerConfig == true
    {
      return true
    }
    return formatters?.onSave == true && formatter != nil
  }
  var toolPermit: ProcessPermit? {
    guard !isDraft, let url = document?.url, url.isInside(root) else { return nil }
    return trust.permit
  }
  func trustProject(remember: Bool = false) {
    trust.grant(root, remember: remember)
    tools = nil
    refreshTools()
    objectWillChange.send()
  }
  @objc func projectRevoked(_ notification: Notification) {
    guard let path = notification.object as? String, path == trust.identity?.path else { return }
    trust.stop()
    projectEnvironment = nil
    formattingID = nil
    formattingStatus = nil
    languageService.reset()
    bindServer()
    objectWillChange.send()
  }
}
