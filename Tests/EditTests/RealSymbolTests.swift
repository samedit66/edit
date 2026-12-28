import AppKit
import LanguageServer
import PluginAPI
import Testing

@testable import edit

// Opt-in tests against disposable source checkouts. Expert can warm its
// project engine well after the LSP initialize response.
extension ProjectTests {
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["EDIT_SYMBOL_PROJECTS"] != nil),
    arguments: ["ty", "basedpyright-langserver", "pylsp", "expert"])
  @MainActor func realSymbolNavigation(_ name: String) async throws {
    _ = NSApplication.shared
    defer {
      cleanup()
      UserDefaults.standard.removePersistentDomain(forName: root.lastPathComponent)
    }
    let env = ProcessInfo.processInfo.environment
    let ex = name == "expert"
    let path = try #require(env["EDIT_SYMBOL_PROJECTS"])
    let project = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(
      ex ? "jason" : "coloredstrings", isDirectory: true)
    let file = project.appendingPathComponent(ex ? "lib/jason.ex" : "src/coloredstrings/logger.py")
    let model = Workspace(
      root: project, preferences: UserDefaults(suiteName: root.lastPathComponent)!)
    let service = model.languageService
    let search = model.search
    let exe = try #require(
      LanguageServerRegistry.executable(ex ? env["EDIT_EXPERT"] ?? name : name))
    let language = ex ? "elixir" : "python"
    service.registry.store(
      LanguageServerProvider(
        id: name, name: name, languageID: language, executable: exe.path,
        arguments: name == "ty" ? ["server"] : name == "pylsp" ? [] : ["--stdio"]))
    model.trustProject()
    service.registry.select(name, language: language)
    model.open(file)
    for _ in 0..<600 where !service.ready { try await Task.sleep(for: .milliseconds(20)) }
    try #require(
      service.capabilities.references && service.capabilities.documentSymbol, "\(service.status)")
    let source = model.editor.string as NSString
    let needle = ex ? "Encode.encode(input" : "StyleBuilder()"
    let location = source.range(of: needle)
    try #require(location.location != NSNotFound)
    let origin = Position.at(location.location + (ex ? 9 : 2), in: model.editor.string)
    model.move(origin)
    func wait() async throws {
      for _ in 0..<600 where search.searching { try await Task.sleep(for: .milliseconds(20)) }
    }
    let symbol = ex ? "encode_to_iodata" : "ColoredFormatter"
    if service.capabilities.workspaceSymbol {
      let query = ex ? "#Jason" : "#StyleBuilder"
      for _ in 0..<(ex ? 50 : 6) {
        model.showWorkspaceSymbols()
        search.update(query)
        try await wait()
        if !search.results.isEmpty { break }
        try await Task.sleep(for: .milliseconds(500))
      }
      print("REAL", name, "workspace", search.results.count)
      let other = search.results.firstIndex { row in
        if case .symbol(let item) = row {
          return item.url.standardizedFileURL != file.standardizedFileURL
            && item.url.standardizedFileURL.path.hasPrefix(project.standardizedFileURL.path)
        }
        return false
      }
      #expect(other != nil)
      if let other {
        search.select(other)
        try await wait()
        #expect(model.document?.url != file && model.root == project)
        model.goBack()
        #expect(model.document?.url == file && model.position == origin)
      }
    }
    model.showDocumentSymbols()
    try await wait()
    print("REAL", name, "document", search.results.count)
    search.update("@" + symbol)
    try await wait()
    #expect(!search.results.isEmpty)
    if !search.results.isEmpty {
      search.openSelected()
      #expect(model.position != origin)
      model.goBack()
      #expect(model.position == origin)
    }
    if !ex {
      try #require(service.capabilities.documentHighlight)
      let local = source.range(of: "_sb.rgb")
      try #require(local.location != NSNotFound)
      model.move(Position.at(local.location + 1, in: model.editor.string))
      for _ in 0..<200 where model.editor.highlights.marks.isEmpty {
        try await Task.sleep(for: .milliseconds(20))
      }
      print("REAL", name, "highlights", model.editor.highlights.marks.count)
      #expect(model.editor.highlights.marks.count >= 5)
      let types = try await service.typeDefinition(at: local.location + 1)
      #expect(types.first?.url.lastPathComponent == "style_builder.py")
      print("REAL", name, "types", types.map { $0.url.lastPathComponent })
      if let type = types.first {
        model.follow(type, action: .typeDefinition)
        #expect(model.document?.url == type.url)
        model.goBack()
      }
      model.move(origin)
    }
    model.findReferences()
    try await wait()
    for _ in 0..<100 where search.lastReferences?.rows.last?.preview == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    let session = try #require(search.lastReferences)
    print(
      "REAL", name, "references", session.rows.count, session.files,
      session.rows.prefix(4).map { $0.path + ":" + $0.label })
    try #require(session.files >= 2)
    if ex { #expect(session.rows.count == 4) }
    #expect(session.rows.first?.target.url.standardizedFileURL == file.standardizedFileURL)
    #expect(session.rows.allSatisfy { !$0.path.hasPrefix("/") && $0.preview?.isEmpty == false })
    if let index = session.rows.firstIndex(where: {
      $0.target.url.standardizedFileURL != file.standardizedFileURL
    }) {
      let row = session.rows[index]
      search.select(index)
      #expect(model.document?.url.standardizedFileURL == row.target.url.standardizedFileURL)
      #expect(model.position.line == row.point.line + 1)
      model.goBack()
      #expect(model.position == origin && model.document?.url == file)
    }
    model.showLastReferences()
    #expect(search.results.count == session.rows.count)
    search.toggleDeclaration()
    try await wait()
    print("REAL", name, "no declaration", search.results.count)
    #expect(search.lastReferences?.includeDeclaration == false)
    #expect(!search.results.isEmpty && search.results.count < session.rows.count)
    model.closeFile()
    await service.shutdown()
  }
}
