import AppKit
import ImagePlugin
import LanguageServer
import PluginAPI
import SwiftUI

@MainActor
private enum DocumentSession {
  case text(Document)
  case viewer(URL, FileFormat, @MainActor (PluginContext) -> AnyView)
  enum ByteSource {
    case text(Document)
    case image
  }
  case raw(BytePage, source: ByteSource? = nil)

  init(url: URL, registry: ExtensionRegistry) throws {
    let format = registry.resolve(url)
    if let format, let viewer = format.viewer {
      guard let view = try viewer.open(url) else { throw EditError.format }
      self = .viewer(url, format, view)
    } else {
      self = .text(try Document(url, format: format, allowLarge: false))
    }
  }
}

enum AutoSave: Int, CaseIterable {
  case halfSecond = 500
  case oneSecond = 1000
  case twoSeconds = 2000
  case fiveSeconds = 5000
  case focusChange = 0

  var delay: Duration? { self == .focusChange ? nil : .milliseconds(rawValue) }

  var title: String {
    switch self {
    case .halfSecond: "After 500 ms"
    case .oneSecond: "After 1 second"
    case .twoSeconds: "After 2 seconds"
    case .fiveSeconds: "After 5 seconds"
    case .focusChange: "On Focus Change"
    }
  }
}

@MainActor
final class Workspace: NSObject, ObservableObject, NSTextViewDelegate {
  var projectHistory: WorkspaceEditHistory?
  @Published private(set) var navigation = NavigationHistory()
  @Published private(set) var recentFiles: [URL] = []
  @Published var recentSelection: RecentSelection?
  @Published var formattingStatus: String?
  var formattingID: UUID?
  @Published private(set) var navigationMessage: String?
  private var messageTask: Task<Void, Never>?
  private var definitionTask: Task<Void, Never>?
  private var choices: [DefinitionTarget] = []
  @Published private(set) var hasProject: Bool
  private var draftURL: URL?
  var isDraft: Bool { draftURL != nil }
  var focusedFolder: URL?
  var creationFolder: URL { focusedFolder ?? root }
  @Published var root: URL
  @Published var entries: [Entry] = [] {
    didSet {
      children = Dictionary(grouping: entries) { $0.url.deletingLastPathComponent().path }
        .mapValues { siblings in
          siblings.sorted {
            if $0.folder != $1.folder { return $0.folder }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
          }
        }
    }
  }
  private var children: [String: [Entry]] = [:]

  var visibleEntries: [Entry] {
    var rows: [Entry] = []
    func appendChildren(of folder: URL) {
      for entry in children[folder.path] ?? [] {
        rows.append(entry)
        if entry.folder && expanded.contains(entry.url) {
          appendChildren(of: entry.url)
        }
      }
    }
    appendChildren(of: root)
    return rows
  }

  @Published var expanded: Set<URL> = []
  let registry: ExtensionRegistry
  @Published private var session: DocumentSession?
  @Published private(set) var showingPreview = false

  var document: Document? {
    if case .text(let file) = session { return file }
    return nil
  }
  var raw: BytePage? {
    if case .raw(let page, _) = session { return page }
    return nil
  }
  var viewer: (url: URL, format: FileFormat, view: @MainActor (PluginContext) -> AnyView)? {
    if case .viewer(let url, let format, let view) = session { return (url, format, view) }
    return nil
  }
  // Language affects presentation only. The document retains its original codec.
  @Published private(set) var language: FileFormat?
  var canPreview: Bool { canSave && language?.preview != nil }
  private func preferenceKey(_ name: String, for file: Document) -> String {
    name + "." + file.url.standardizedFileURL.resolvingSymlinksInPath().path
  }
  private func rememberLocation() {
    guard !isDraft, canSave, !showingPreview, let file = document else { return }
    let key = preferenceKey("location", for: file)
    if position == Position(), (editor.scrollY ?? 0) <= 0 {
      preferences.removeObject(forKey: key)
      return
    }
    var values: [String: Any] = ["line": position.line, "column": position.column]
    if let y = editor.scrollY { values["scroll"] = Double(max(0, y)) }
    preferences.set(values, forKey: key)
  }
  private func restoreLocation(for file: Document) {
    let values = preferences.dictionary(forKey: preferenceKey("location", for: file))
    let point = Position(line: values?["line"] as? Int ?? 1, column: values?["column"] as? Int ?? 1)
    move(point, afterLayout: true)
    if let y = values?["scroll"] as? Double, y.isFinite {
      editor.pendingScroll = .offset(y)
    }
  }
  private func savedLanguage(for file: Document) -> FileFormat? {
    guard let id = preferences.string(forKey: preferenceKey("language", for: file)) else {
      return file.format
    }
    // Plugin IDs are nonempty. An empty ID records an explicit Unknown selection.
    if id.isEmpty { return nil }
    return registry.languages.first { $0.manifest.id == id } ?? file.format
  }
  var hasLanguageOverride: Bool {
    guard let file = document else { return false }
    return preferences.string(forKey: preferenceKey("language", for: file)) != nil
  }
  func selectLanguage(_ format: FileFormat?) {
    guard canSave, let file = document, format?.editable != false else { return }
    preferences.set(format?.manifest.id ?? "", forKey: preferenceKey("language", for: file))
    applyLanguage(format)
  }
  func resetLanguage() {
    guard canSave, let file = document else { return }
    preferences.removeObject(forKey: preferenceKey("language", for: file))
    applyLanguage(file.format)
  }
  private func applyLanguage(_ format: FileFormat?) {
    showingPreview = false
    language = format
    bindServer()
    editor.updateTabStops()
    editor.highlighting.update(editor, syntax: language?.syntax, registry: registry, typing: false)
    focusEditor()
  }
  let imageControls = ImageControls()
  var showingImage: Bool {
    unsupported == nil
      && (viewer?.format.viewer is ImageViewer
        || (showingPreview && language?.preview is SVGPreview))
  }
  var canReturnToImage: Bool {
    if case .raw(_, .image) = session { return true }
    return false
  }
  var canReturnToText: Bool {
    if case .raw(_, .text) = session { return true }
    return false
  }
  func returnToText() {
    guard case .raw(_, .text(let source)) = session else { return }
    session = .text(source)
    bindServer()
    checkDisk()
    focusEditor()
  }
  private(set) var previewFragment: String?

  func openPreviewLink(_ url: URL, fragment: String?) {
    open(url)
    if document?.url == url, language?.preview?.id == "markdown.preview" {
      switchView(preview: true)
      previewFragment = fragment
    }
  }

  func switchView(preview: Bool) {
    guard canPreview else { return }
    if preview && !showingPreview {
      rememberLocation()
      editor.keepScroll()
    }
    editor.cancelNavigation()
    previewFragment = nil
    showingPreview = preview
    if !preview { focusEditor() }
  }
  private func focusEditor() {
    DispatchQueue.main.async { [self] in
      guard document != nil, unsupported == nil, !showingPreview else { return }
      editor.window?.makeFirstResponder(editor)
      editor.restoreScroll()
    }
  }
  private struct PendingFile {
    let url: URL
    let root: URL
    let point: Position?
    var needsCheck = false
  }
  @Published private var pendingFile: PendingFile?
  var needsTextCheck: Bool { pendingFile?.needsCheck == true }

  var unsupported: URL? { pendingFile?.url }
  var canSave: Bool { document != nil && unsupported == nil }
  var activeURL: URL? { unsupported ?? raw?.url ?? viewer?.url ?? document?.url }
  @Published var position = Position()
  @Published var dirty = false
  @Published var warning: String?
  @Published var selectedProblem: ProblemRow.ID?
  @Published var onlyCurrentProblems = false
  @Published var problemFilter = ""
  @Published var problemLevels: Set<Int> = [1, 2, 3, 4]
  @Published var problemsVisible = false
  @objc func toggleProblems() {
    problemsVisible.toggle()
    if !problemsVisible { focusEditor() }
  }
  lazy var search = ProjectSearch(self)
  @Published var sidebar = true
  let editor = TextEditor()
  let languageService: LanguageService

  @Published private(set) var editorConfig = EditorConfig()
  private var configResolver = EditorConfigResolver()
  // Timer saves clear dirty, but a later close must still finish the edited file.
  private var needsCleanup = false
  private(set) var detectedIndentation: Indentation.Detection?
  private var originalNewline = "\n"
  var newline: String { editorConfig.newline ?? originalNewline }

  private static func detectNewline(_ text: String) -> String {
    text.first { $0 == "\r\n" || $0 == "\n" || $0 == "\r" }.map(String.init) ?? "\n"
  }

  func refreshEditorConfig() {
    let next = document.map { configResolver.resolve($0.url) } ?? EditorConfig()
    if next != editorConfig {
      if next.newline == nil { originalNewline = Self.detectNewline(editor.string) }
      if next.maxLineLength != editorConfig.maxLineLength { editor.needsDisplay = true }
      editorConfig = next
      editor.updateTabStops()
    }
  }

  private func cleanupIfNeeded() {
    guard needsCleanup, canSave, !paused, !dialog, !editor.hasMarkedText() else { return }
    refreshEditorConfig()
    if let bom = editorConfig.utf8BOM, document?.hasBOM != bom { dirty = true }
    let plan = editorConfig.cleanup(editor.string)
    if let last = plan.changes.last {
      // Saving at EOF should leave the caret on the line being edited.
      let caret = editor.selectedRange()
      var selection: NSRange?
      if caret.length == 0, caret.location == editor.string.utf16.count,
        NSMaxRange(last.range) == caret.location, !last.text.isEmpty,
        editor.string.last?.isNewline == false
      {
        selection = NSRange(
          location: plan.position(caret.location) - last.text.utf16.count, length: 0)
      }
      do { try editor.applyPlan(plan, selection: selection) } catch {
        warning = error.localizedDescription
        paused = true
        return
      }
    }
    needsCleanup = false
  }

  var toolTask: Task<Void, Never>?
  var toolSnapshot: ToolSnapshot?
  var checkingTools: Bool { toolTask != nil && toolSnapshot == nil }
  var toolsCheckedAt: Date?
  var projectEnvironment: ProjectEnvironment?
  var tools: ToolContext?
  let trust: ProjectTrust
  func bindServer() {
    languageService.bind(url: isDraft ? nil : document?.url, format: language, root: root)
  }
  private let preferences: UserDefaults
  @Published private(set) var fontSize: Int

  func resizeFont(by delta: Int) { resizeFont(to: fontSize + delta) }

  func resizeFont(to size: Int) {
    fontSize = Typography.clamp(size)
    preferences.set(fontSize, forKey: "fontSize")
    editor.resizeText(to: fontSize)
    editor.updateTabStops()
  }

  func resetFont() { resizeFont(to: Typography.standard) }
  // Keep the launch file independent of the current selection in the project.
  struct LaunchSession {
    let configuration: FormatManifest.Session
    var saved: Document
    var baseline: Document
  }
  @Published private(set) var launchSession: LaunchSession?
  var atLaunchFile: Bool {
    guard let launchSession else { return false }
    return canSave && document?.url == launchSession.saved.url
  }
  private var saveTask: Task<Void, Never>?
  var autoSave: AutoSave {
    get {
      (preferences.object(forKey: "autoSaveDelay") as? Int).flatMap(AutoSave.init(rawValue:))
        ?? .oneSecond
    }
    set {
      guard newValue != autoSave else { return }
      objectWillChange.send()
      preferences.set(newValue.rawValue, forKey: "autoSaveDelay")
      if dirty && !dialog && formattingID == nil { scheduleSave() }
    }
  }
  private var indexTask: Task<[Entry], Never>?
  private var paused = false
  private var dialog = false

  init(
    root: URL, preferences: UserDefaults = Preferences.shared,
    registry: ExtensionRegistry = .builtins, hasProject: Bool = true
  ) {
    trust = ProjectTrust(preferences)
    self.hasProject = hasProject
    self.registry = registry
    languageService = LanguageService(
      editor: editor,
      registry: LanguageServerRegistry(preferences: preferences, builtins: registry.servers))
    self.preferences = preferences
    fontSize = Typography.clamp(
      preferences.object(forKey: "fontSize") as? Int ?? Typography.standard)
    self.root = root
    super.init()
    trust.open(root)
    NotificationCenter.default.addObserver(
      self, selector: #selector(projectRevoked(_:)), name: ProjectTrust.revoked, object: nil)
    languageService.refresh = { [weak self] in self?.objectWillChange.send() }
    // Select TextKit 1 before the first layout pass for the line-number gutter.
    _ = editor.layoutManager
    editor.isRichText = false
    editor.importsGraphics = false
    editor.allowsUndo = true
    editor.usesFindBar = true
    editor.isAutomaticQuoteSubstitutionEnabled = false
    editor.isAutomaticDashSubstitutionEnabled = false
    editor.isAutomaticTextReplacementEnabled = false
    editor.isAutomaticSpellingCorrectionEnabled = false
    editor.resizeText(to: fontSize)
    editor.workspace = self
    editor.delegate = self
  }
  var path: String {
    guard let activeURL else { return (root.path as NSString).abbreviatingWithTildeInPath }
    let folder = pendingFile?.root ?? root
    guard activeURL.pathComponents.starts(with: folder.pathComponents) else {
      return (activeURL.path as NSString).abbreviatingWithTildeInPath
    }
    return activeURL.pathComponents.dropFirst(folder.pathComponents.count).joined(separator: "/")
  }
  private var indexed = false
  func refresh() {
    guard hasProject else { return }
    indexTask?.cancel()
    let job = Task.detached(priority: .userInitiated) { [root] in Entry.list(root) }
    indexTask = job
    Task {
      let list = await job.value
      guard !job.isCancelled else { return }
      if indexed {
        var previous = Dictionary(
          uniqueKeysWithValues: entries.filter { !$0.folder }.map { ($0.url, $0) })
        var created = [URL]()
        var changed = [URL]()
        for file in list where !file.folder {
          if let old = previous.removeValue(forKey: file.url) {
            if old.modified != file.modified { changed.append(file.url) }
          } else {
            created.append(file.url)
          }
        }
        languageService.filesChanged(created, event: .created)
        languageService.filesChanged(changed)
        languageService.filesChanged(Array(previous.keys), event: .deleted)
      }
      indexed = true
      entries = list
      search.refreshFiles()
    }
  }
  func reveal(_ url: URL) {
    guard url.pathComponents.starts(with: root.pathComponents) else { return }
    var parent = url.deletingLastPathComponent()
    while parent.pathComponents.count > root.pathComponents.count {
      expanded.insert(parent)
      parent = parent.deletingLastPathComponent()
    }
  }
  func select(_ hit: Hit) {
    if hit.item.folder {
      reveal(hit.item.url)
      expanded.insert(hit.item.url)
      sidebar = true
      search.clear()
    } else {
      open(
        hit.item.url, at: hit.snippet == nil ? nil : Position(line: hit.line, column: hit.column),
        match: hit.snippet == nil ? nil : search.query)
    }
  }
  func open(_ url: URL, at point: Position? = nil, match: String? = nil, focus: Bool = true) {
    editor.cancelNavigation()
    let origin = location
    if let point, document?.url == url, canSave {
      showingPreview = false
      search.clear()
      move(point)
    } else {
      guard finish() else { return }
      do {
        if raw?.url == url && !canReturnToImage {
          search.clear()
          pendingFile = nil
          if canReturnToText { returnToText() }
          if let point, document != nil { move(point) }
          return
        }
        let next: DocumentSession
        if let file = document, file.url == url, file.format == nil,
          file.original.count > Document.automaticTextLimit
        {
          next = .text(file)
        } else {
          next = try DocumentSession(url: url, registry: registry)
        }
        pendingFile = nil
        search.clear()
        reveal(url)
        guard case .text(let file) = next else {
          load(next, at: Position())
          return
        }
        showingPreview = false
        if document?.url != url || document?.original != file.original {
          load(next, at: point)
        } else if let point {
          move(point)
        }
      } catch let error as EditError where error == .format || error == .large {
        requestPreview(url, in: root, at: point, large: error == .large)
        return
      } catch {
        show(error)
        return
      }
    }
    navigation.record(origin, to: location)
    // On first open SwiftUI attaches the text view after loading the document.
    DispatchQueue.main.async { [self] in
      guard activeURL == url, !showingPreview, let window = editor.window else { return }
      if focus { window.makeFirstResponder(editor) }
      let caret = editor.selectedRange()
      editor.restoreScroll()
      guard let match, !match.isEmpty else { return }
      let text = editor.string as NSString
      let range = text.range(
        of: match,
        options: search.searchCase.isSensitive(to: match)
          ? .anchored : [.anchored, .caseInsensitive],
        range: NSRange(location: caret.location, length: text.length - caret.location))
      if range.location != NSNotFound { editor.showFindIndicator(for: range) }
    }
  }
  private func requestPreview(_ url: URL, in folder: URL, at point: Position?, large: Bool) {
    editor.cancelNavigation()
    editor.keepScroll()
    search.clear()
    if folder == root { reveal(url) }
    pendingFile = PendingFile(url: url, root: folder, point: point, needsCheck: large)
  }
  func checkText() async {
    guard let pending = pendingFile, pending.needsCheck else { return }
    do {
      let file = try await Task.detached { try Document(pending.url, format: nil) }.value
      guard !Task.isCancelled, unsupported == pending.url else { return }
      acceptPreview(.text(file))
      focusEditor()
    } catch EditError.format {
      if !Task.isCancelled && unsupported == pending.url { pendingFile?.needsCheck = false }
    } catch {
      if !Task.isCancelled && unsupported == pending.url { show(error) }
    }
  }
  private func acceptPreview(_ next: DocumentSession) {
    guard let pending = pendingFile else { return }
    if pending.root != root {
      changeRoot(pending.root)
      reveal(pending.url)
    }
    load(next, at: pending.point)
  }
  func cancelPreview() {
    if let waitedFile, unsupported == waitedFile, let cancelWait {
      cancelWait()
      return
    }
    pendingFile = nil
    focusEditor()
  }
  func viewBytes(at offset: UInt64 = 0) {
    guard finish(), let url = activeURL else { return }
    do {
      let page = try BytePage(url, offset: offset)
      if pendingFile != nil {
        acceptPreview(.raw(page))
      } else if viewer?.format.viewer is ImageViewer {
        session = .raw(page, source: .image)
      } else if case .raw(_, let source) = session {
        session = .raw(page, source: source)
      } else if let file = document {
        showingPreview = false
        editor.keepScroll()
        session = .raw(page, source: .text(file))
        languageService.close()
      }
    } catch { show(error) }
  }
  var waitedFile: URL?
  var closeWaitedWindow: (() -> Void)?
  var cancelWait: (() -> Void)?

  func closeFile() {
    if let waitedFile, activeURL == waitedFile, let closeWaitedWindow {
      closeWaitedWindow()
      return
    }
    guard activeURL != nil, finish() else { return }
    search.clear()
    load(nil, at: Position())
  }
  private func load(_ next: DocumentSession?, at point: Position?) {
    saveTask?.cancel()
    pendingFile = nil
    showingPreview = false
    session = next
    recentSelection = nil
    if !isDraft, let url = activeURL {
      recentFiles.removeAll { $0 == url }
      recentFiles.insert(url, at: 0)
      if recentFiles.count > 30 { recentFiles.removeLast() }
    }
    language = document.flatMap { savedLanguage(for: $0) }
    editor.resetHistory()
    editor.string = document?.text ?? ""
    originalNewline = Self.detectNewline(editor.string)
    detectedIndentation = Indentation.detect(editor.string)
    bindServer()
    editorConfig = document.map { configResolver.resolve($0.url) } ?? EditorConfig()
    editor.updateTabStops()
    needsCleanup = false
    editor.highlighting.update(
      editor, syntax: language?.syntax, registry: registry, typing: false)
    dirty = false
    paused = false
    warning = nil
    if point == nil, let file = document {
      restoreLocation(for: file)
    } else {
      move(point ?? Position(), afterLayout: document != nil)
    }
  }
  func move(_ point: Position, afterLayout: Bool = false) {
    let range = NSRange(location: point.offset(in: editor.string), length: 0)
    editor.setSelectedRange(range)
    editor.scrollRangeToVisible(range)
    editor.pendingScroll = nil
    if afterLayout || editor.window == nil {
      editor.pendingScroll = range.location == 0 ? .offset(0) : .caret
      DispatchQueue.main.async { [weak editor] in editor?.restoreScroll() }
    }
    position = Position.at(range.location, in: editor.string)
  }
  func textViewDidChangeSelection(_ notification: Notification) {
    cancelDefinition()
    editor.completions.selectionChanged()
    editor.highlights.update(editor)
    position = Position.at(editor.selectedRange().location, in: editor.string)
  }
  func textDidChange(_ notification: Notification) {
    guard canSave else { return }
    if formattingID != nil { editor.refactor.cancel() }
    editor.highlighting.update(
      editor, syntax: language?.syntax, registry: registry, typing: true)
    if let url = document?.url { search.edited(url) }
    languageService.update()
    dirty = true
    needsCleanup = true
    scheduleSave()
  }
  private func scheduleSave() {
    saveTask?.cancel()
    guard let delay = autoSave.delay else {
      saveTask = nil
      return
    }
    saveTask = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      guard !Task.isCancelled else { return }
      self?.save()
    }
  }
  var canRefactor: Bool {
    canSave && !showingPreview && !paused && launchSession == nil && editor.isEditable
      && !editor.hasMarkedText()
  }

  func pauseForReview() {
    dialog = true
    saveTask?.cancel()
  }
  func resumeAfterReview() {
    dialog = false
    editor.window?.makeFirstResponder(editor)
    if dirty { save() }
  }

  func commitProjectEdits(_ batch: WorkspaceEdits) async throws {
    let wasDialog = dialog
    dialog = true
    editor.isEditable = false
    defer {
      editor.isEditable = true
      dialog = wasDialog
      if !dialog && dirty { scheduleSave() }
    }
    try await Task.detached(priority: .userInitiated) { try batch.write() }.value
    if let current = batch.files.first(where: {
      $0.url.standardizedFileURL == document?.url.standardizedFileURL
    }) {
      saveTask?.cancel()
      let selection = current.plan.mapSelection(editor.selectedRange(), in: editor.string)
      editor.keepScroll()
      editor.resetHistory()
      session = .text(current.after)
      editor.string = current.after.text
      originalNewline = Self.detectNewline(current.after.text)
      detectedIndentation = Indentation.detect(current.after.text)
      editor.updateTabStops()
      needsCleanup = false
      editor.highlighting.update(
        editor, syntax: language?.syntax, registry: registry, typing: false)
      editor.setSelectedRange(selection)
      editor.restoreScroll()
      dirty = false
      languageService.update()
      languageService.save()
    }
    languageService.filesChanged(batch.files.map(\.url))
    search.reset()
  }

  func save() {
    guard canSave, dirty, !paused, !dialog, var file = document else { return }
    do {
      let previous = file
      try file.save(editor.string, bom: editorConfig.utf8BOM)
      if previous.isNew { includeNewFile(file.url) }
      languageService.save()
      if var edit = launchSession, edit.saved.url == file.url {
        // An external reload starts a new baseline for our subsequent writes.
        if edit.saved.original != previous.original { edit.baseline = previous }
        edit.saved = file
        launchSession = edit
      }
      session = .text(file)
      dirty = false
      warning = nil
    } catch {
      paused = true
      warning = error.localizedDescription
    }
  }
  func checkDisk() {
    refreshEditorConfig()
    guard unsupported == nil, !dialog, !paused, let file = document, !file.isNew else { return }
    do {
      // Large fallback files are opt-in. Avoid decoding them on every timer tick.
      if file.format == nil, file.original.count > Document.automaticTextLimit,
        try file.hasSameModificationDate()
      {
        return
      }
      let disk = try Document(file.url, format: file.format)
      guard disk.original != file.original else {
        if disk.modified != file.modified { session = .text(disk) }
        return
      }
      if dirty { throw EditError.conflict }
      let wasPreview = showingPreview
      load(.text(disk), at: position)
      showingPreview = wasPreview
    } catch {
      warning = error.localizedDescription
      paused = true
    }
  }
  func saveExplicitly() {
    if isDraft {
      _ = promptForDraft(closing: false)
      return
    }
    refreshEditorConfig()
    needsCleanup = true
    if document?.isNew == true { dirty = true }
    guard toolPermit != nil, let settings = formatters, settings.onSave, settings.choice != "none",
      let url = document?.url
    else {
      _ = finish()
      return
    }
    guard canFormat() else {
      notice("Document formatter unavailable")
      _ = finish()
      return
    }
    editor.refactor.run { model in
      guard model.document?.url == url else { return }
      model.saveTask?.cancel()
      do {
        try await model.formatDocument()
      } catch is CancellationError {
        if model.document?.url == url && model.dirty { model.scheduleSave() }
        return
      } catch {
        if !Task.isCancelled { model.notice("Formatting failed · " + error.localizedDescription) }
      }
      if model.document?.url == url { _ = model.finish() }
    }
  }

  func finish() -> Bool {
    if isDraft { return promptForDraft(closing: true) }
    guard !dialog else { return false }
    cleanupIfNeeded()
    rememberLocation()
    save()
    if !dirty { return true }
    return resolve()
  }
  @discardableResult func resolve() -> Bool {
    if isDraft { return promptForDraft(closing: false) }
    guard let file = document, !dialog else { return false }
    dialog = true
    defer { dialog = false }
    let alert = NSAlert()
    alert.messageText = "Saving paused"
    alert.informativeText = warning ?? "Could not save your edits."
    alert.addButton(withTitle: "Keep Editing")
    alert.addButton(withTitle: "Save Copy…")
    let disk = try? Document(file.url, format: file.format)
    if let disk {
      alert.addButton(withTitle: "Discard Edits and Reload")
      let preview = NSScrollView(frame: NSRect(x: 0, y: 0, width: 440, height: 160))
      preview.hasVerticalScroller = true
      let view = NSTextView(frame: preview.bounds)
      view.isEditable = false
      view.string = "On disk\n" + disk.text
      preview.documentView = view
      alert.accessoryView = preview
    }
    switch alert.runModal() {
    case .alertSecondButtonReturn:
      guard let url = chooseDestination(copyOf: file) else { return false }
      do {
        let copy = try writeNewFile(editor.string, to: url, copying: file)
        includeNewFile(url)
        load(.text(copy), at: position)
        return true
      } catch { show(error) }
    case .alertThirdButtonReturn:
      if let disk {
        let wasPreview = showingPreview
        load(.text(disk), at: position)
        showingPreview = wasPreview
        return true
      }
    default: break
    }
    return false
  }
  private func includeNewFile(_ url: URL) {
    if !url.pathComponents.starts(with: root.pathComponents) {
      changeRoot(url.deletingLastPathComponent())
    } else {
      refresh()
    }
    reveal(url)
  }
  private func chooseDestination(copyOf file: Document? = nil, in folder: URL? = nil) -> URL? {
    let panel = NSSavePanel()
    panel.directoryURL = folder ?? root
    panel.isExtensionHidden = false
    if let file, file.format == nil {
      panel.nameFieldStringValue = file.url.lastPathComponent + ".copy"
      panel.message = "Save a UTF-8 copy without replacing the original."
      return panel.runModal() == .OK ? panel.url : nil
    }
    let extensions = registry.creatable.flatMap { $0.manifest.files.extensions }
    guard
      let ext = registry.creatable.first(where: { $0.preview == nil && $0.syntax == nil })?.manifest
        .files.extensions
        .first ?? extensions.first
    else {
      show(EditError.format)
      return nil
    }
    panel.message = "Supported extensions: " + extensions.map { "." + $0 }.joined(separator: ", ")
    panel.nameFieldStringValue = file?.url.lastPathComponent ?? "Untitled.\(ext)"
    let picker = NSPopUpButton()
    for format in registry.creatable {
      let suffix = format.manifest.files.extensions[0]
      picker.addItem(withTitle: "\(format.manifest.name) (.\(suffix))")
    }
    let initial = (panel.nameFieldStringValue as NSString).pathExtension.lowercased()
    if let index = registry.creatable.firstIndex(where: {
      $0.manifest.files.extensions.contains(initial)
    }) {
      picker.selectItem(at: index)
    }
    picker.sizeToFit()
    picker.target = self
    picker.action = #selector(changeFormat)
    panel.accessoryView = picker
    guard panel.runModal() == .OK, let url = panel.url else { return nil }
    guard registry.resolve(url)?.editable == true else {
      show(EditError.format)
      return nil
    }
    return url
  }
  @objc private func changeFormat(_ picker: NSPopUpButton) {
    guard let panel = picker.window as? NSSavePanel else { return }
    let suffix = registry.creatable[picker.indexOfSelectedItem].manifest.files.extensions[0]
    panel.nameFieldStringValue =
      (panel.nameFieldStringValue as NSString).deletingPathExtension + "." + suffix
  }
  private func writeNewFile(_ source: String, to url: URL, copying sourceFile: Document? = nil)
    throws
    -> Document
  {
    let asUnknown = sourceFile != nil && sourceFile?.format == nil
    let format = asUnknown ? nil : registry.resolve(url)
    guard asUnknown || format?.editable == true else { throw EditError.format }
    var resolver = EditorConfigResolver()
    let bom = resolver.resolve(url).utf8BOM ?? sourceFile?.hasBOM ?? false
    let data = try Document.encode(source, using: format?.editor ?? UTF8Editor.fallback, bom: bom)
    try data.write(to: url, options: .withoutOverwriting)
    return try Document(url, format: format)
  }
  func create() { create(in: focusedFolder) }

  func create(in folder: URL?) {
    guard finish() else { return }
    if !hasProject {
      do { try newDraft() } catch { show(error) }
      return
    }
    guard let url = chooseDestination(in: folder) else { return }
    do {
      let file = try writeNewFile("", to: url)
      includeNewFile(url)
      search.clear()
      load(.text(file), at: Position())
      focusEditor()
    } catch { show(error) }
  }
  func chooseProject() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { try start(Target(url.path, useGitRoot: false)) } catch { show(error) }
  }
  private func changeRoot(_ folder: URL) {
    hasProject = true
    focusedFolder = nil
    if root != folder {
      trust.open(folder)
      search.reset()
      selectedProblem = nil
      problemFilter = ""
      languageService.reset()
      projectHistory = nil
      recentFiles.removeAll()
      recentSelection = nil
      navigation = NavigationHistory()
    }
    root = folder
    indexed = false
    expanded = []
    search.clear()
    entries = []
    refresh()
  }
  func launch(_ target: Target) throws -> Bool {
    try start(target)
    guard let file = document, !file.isNew, let configuration = file.format?.manifest.session else {
      return false
    }
    launchSession = LaunchSession(configuration: configuration, saved: file, baseline: file)
    return true
  }

  func returnToFile() {
    guard let url = launchSession?.saved.url, !atLaunchFile else { return }
    do {
      let target = try Target(url.path)
      if target.root == root { open(url) } else { try start(target) }
    } catch { show(error) }
  }

  func finishLaunch() -> Bool {
    guard launchSession != nil else { return finish() }
    // A close request from another file brings the launch document back for review.
    guard atLaunchFile else {
      returnToFile()
      return false
    }
    guard !dialog, !paused else { return false }
    let before = document?.original
    checkDisk()
    guard !paused, before == document?.original else { return false }
    cleanupIfNeeded()
    rememberLocation()
    save()
    return !dirty && !paused
  }

  func cancelSession() -> Int32? {
    guard var edit = launchSession, edit.configuration.actions.contains(.cancel), !dialog else {
      return nil
    }
    if document?.url != edit.saved.url && !finish() { return nil }
    saveTask?.cancel()
    do {
      // Document.save checks the last saved bytes before replacing anything.
      try edit.saved.save(edit.baseline.text, bom: edit.baseline.hasBOM)
    } catch {
      let reason =
        error as? EditError == .conflict ? "File changed on disk." : error.localizedDescription
      FileHandle.standardError.write(
        Data("edit: could not restore \(edit.saved.url.path): \(reason)\n".utf8)
      )
    }
    return EXIT_FAILURE
  }

  func start(_ target: Target) throws {
    guard finish() else { return }
    sidebar = true
    let next: DocumentSession?
    do {
      if target.isNew, let url = target.file {
        next = .text(try Document(new: url, registry: registry))
      } else {
        next = try target.file.map { try DocumentSession(url: $0, registry: registry) }
      }
    } catch let error as EditError where error == .format || error == .large {
      guard let url = target.file else { throw error }
      if activeURL == nil { changeRoot(target.root) }
      requestPreview(
        url, in: target.root, at: target.point,
        large: error == .large)
      return
    }
    changeRoot(target.root)
    load(next, at: target.point)
    if let url = target.file { reveal(url) }
    focusEditor()
  }
  func show(_ error: Error) { NSAlert(error: error).runModal() }
}

extension Workspace: NSMenuItemValidation, NSToolbarItemValidation {
  func validateToolbarItem(_ item: NSToolbarItem) -> Bool { canPerform(item.action) }

  func addPreviewCommand(to view: NSMenu) {
    let preview = view.addItem(
      withTitle: "Toggle Preview", action: #selector(togglePreview), keyEquivalent: "V")
    preview.target = self
  }
  func validateMenuItem(_ item: NSMenuItem) -> Bool {
    if item.action == #selector(larger) { item.title = showingImage ? "Zoom In" : "Larger Text" }
    if item.action == #selector(smaller) { item.title = showingImage ? "Zoom Out" : "Smaller Text" }
    return !(NSApp.keyWindow?.delegate is SettingsWindow) && canPerform(item.action)
  }
  private func canPerform(_ action: Selector?) -> Bool {
    switch action {
    case #selector(undoProjectEdit): return canRefactor && projectHistory?.undone == false
    case #selector(redoProjectEdit): return canRefactor && projectHistory?.undone == true
    case #selector(togglePreview): return canPreview
    case #selector(goBack): return location != nil && navigation.next(.back) != nil
    case #selector(goForward): return location != nil && navigation.next(.forward) != nil
    case #selector(findReferences):
      return location != nil && languageService.capabilities.references
    case #selector(nextReference), #selector(previousReference):
      return location != nil && search.lastReferences?.stale == false
        && search.lastReferences?.rows.isEmpty == false
    case #selector(showLastReferences):
      return location != nil && search.lastReferences?.rows.isEmpty == false
    case #selector(showWorkspaceSymbols):
      return location != nil && languageService.capabilities.workspaceSymbol
    case #selector(showDocumentSymbols):
      return location != nil && languageService.capabilities.documentSymbol
    case #selector(goToTypeDefinition):
      return location != nil && languageService.capabilities.typeDefinition
    case #selector(goToImplementation): return location != nil && languageService.canImplement
    case #selector(goToDefinition): return location != nil && languageService.canDefine
    case #selector(showHover):
      return location != nil && (languageService.canHover || !editor.diagnostics.isEmpty)
    default: return true
    }
  }
  @objc private func togglePreview() { switchView(preview: !showingPreview) }
}

extension Workspace {
  private var location: NavigationLocation? {
    guard canSave, !showingPreview, let document else { return nil }
    return NavigationLocation(url: document.url, position: position, scroll: editor.scrollY)
  }

  func jump(_ point: Position) {
    let origin = location
    editor.cancelNavigation()
    move(point)
    navigation.record(origin, to: location)
  }

  func cancelDefinition() {
    definitionTask?.cancel()
    definitionTask = nil
    choices = []
  }

  func notice(_ message: String) {
    messageTask?.cancel()
    navigationMessage = message
    messageTask = Task { [weak self] in
      do { try await Task.sleep(for: .seconds(2)) } catch { return }
      self?.navigationMessage = nil
    }
  }

  @objc func goBack() { traverse(.back) }
  @objc func goForward() { traverse(.forward) }

  private func traverse(_ direction: NavigationHistory.Direction) {
    guard let origin = location else { return }
    editor.cancelNavigation()
    while let target = navigation.next(direction) {
      if target.url != document?.url && !FileManager.default.fileExists(atPath: target.url.path) {
        navigation.consume(direction, from: nil)
        continue
      }
      do {
        let file = try destination(target.url)
        guard visit(file, at: target.position) else { return }
        if let scroll = target.scroll { editor.pendingScroll = .offset(scroll) }
        navigation.consume(direction, from: origin)
      } catch { notice("Could not open \(target.url.lastPathComponent)") }
      return
    }
    notice("Location no longer available")
  }

  private func destination(_ url: URL) throws -> Document {
    guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else {
      throw EditError.format
    }
    if let document, document.url.standardizedFileURL == url.standardizedFileURL { return document }
    return try Document(url, format: registry.resolve(url), allowLarge: false)
  }

  private func visit(_ file: Document, at point: Position) -> Bool {
    if file.url == document?.url {
      move(point, afterLayout: true)
    } else {
      guard finish() else { return false }
      search.clear()
      reveal(file.url)
      load(.text(file), at: point)
    }
    focusEditor()
    return true
  }

  enum SymbolAction: String {
    case definition = "Definition"
    case implementation = "Implementation"
    case typeDefinition = "Type definition"
  }

  func follow(_ target: DefinitionTarget, action: SymbolAction = .definition) {
    followLocation(target, label: action.rawValue)
  }
  @discardableResult func followLocation(
    _ target: DefinitionTarget, label: String, expectedHash: Int? = nil
  ) -> Bool {
    guard let origin = location else { return false }
    do {
      let file = try destination(target.url)
      let source = file.url == document?.url ? editor.string : file.text
      if let expectedHash {
        let changedOnDisk =
          file.url == document?.url && (try? Data(contentsOf: file.url)) != file.original
        if changedOnDisk || expectedHash != source.hashValue {
          search.invalidateReferences(file.url)
          notice("References changed. Run Find All References again.")
          return false
        }
      }
      guard let range = LineIndex(source).range(target.selectionRange, strict: true),
        Range(range, in: source) != nil
      else {
        notice("Invalid \(label.lowercased()) range")
        return false
      }
      let point = Position.at(range.location, in: source)
      guard visit(file, at: point) else { return false }
      search.clear()
      navigation.record(origin, to: location)
      if range.length > 0, editor.window != nil {
        editor.restoreScroll()
        editor.showFindIndicator(for: range)
      }
      return true
    } catch {
      notice("\(label) unavailable")
      return false
    }
  }

  @objc func findReferences() {
    search.references(at: editor.symbolOffset(at: editor.selectedRange().location))
  }
  @objc func nextReference() { search.stepReference(1) }
  @objc func previousReference() { search.stepReference(-1) }
  @objc func showLastReferences() { search.showLastReferences() }
  @objc func showWorkspaceSymbols() { search.showSymbols("#") }
  @objc func showDocumentSymbols() { search.showSymbols("@") }

  @objc func goToDefinition() {
    lookup(.definition, at: editor.symbolOffset(at: editor.selectedRange().location))
  }

  @objc func goToTypeDefinition() {
    lookup(.typeDefinition, at: editor.symbolOffset(at: editor.selectedRange().location))
  }
  @objc func goToImplementation() {
    lookup(.implementation, at: editor.symbolOffset(at: editor.selectedRange().location))
  }

  func lookup(_ action: SymbolAction, at offset: Int) {
    let supported =
      switch action {
      case .definition: languageService.canDefine
      case .implementation: languageService.canImplement
      case .typeDefinition: languageService.capabilities.typeDefinition
      }
    editor.completions.dismiss(reset: true)
    guard location != nil, supported, !editor.hasMarkedText() else { return }
    editor.cancelNavigation()
    definitionTask = Task { [weak self, languageService] in
      do {
        let results: [DefinitionTarget]
        switch action {
        case .definition: results = try await languageService.definition(at: offset)
        case .typeDefinition: results = try await languageService.typeDefinition(at: offset)
        case .implementation: results = try await languageService.implementation(at: offset)
        }
        let targets = results.filter { target in
          let start = target.selectionRange.start
          return target.url.isFileURL && (0..<Int.max).contains(start.line)
            && (0..<Int.max).contains(start.character)
        }
        guard let self, !Task.isCancelled else { return }
        self.definitionTask = nil
        if targets.isEmpty {
          self.notice(action.rawValue + (results.isEmpty ? " not found" : " unavailable"))
        } else if targets.count == 1 {
          self.follow(targets[0], action: action)
        } else {
          self.chooseDefinition(targets, at: offset, action: action)
        }
      } catch is CancellationError {} catch {
        if !Task.isCancelled { self?.notice("\(action.rawValue) request failed") }
      }
    }
  }

  private func chooseDefinition(_ targets: [DefinitionTarget], at offset: Int, action: SymbolAction)
  {
    choices = targets
    defer { choices = [] }
    let menu = NSMenu()
    let files = Dictionary(grouping: Set(targets.map(\.url)), by: \.lastPathComponent)
    for (i, target) in targets.enumerated() {
      let start = target.selectionRange.start
      let name = target.url.lastPathComponent
      let path =
        files[name]?.count == 1 ? name : (target.url.path as NSString).abbreviatingWithTildeInPath
      let title = "\(path)  ·  \(start.line + 1):\(start.character + 1)"
      let item = menu.addItem(
        withTitle: title, action: #selector(pickDefinition(_:)), keyEquivalent: "")
      item.target = self
      item.tag = i
      item.representedObject = action
      item.toolTip = target.url.path
    }
    menu.popUp(positioning: nil, at: editor.anchor(at: offset), in: editor)
  }

  @objc private func pickDefinition(_ item: NSMenuItem) {
    if choices.indices.contains(item.tag), let action = item.representedObject as? SymbolAction {
      follow(choices[item.tag], action: action)
    }
  }

  @objc func showHover() {
    guard location != nil else { return }
    editor.showHover(at: editor.selectedRange().location)
  }

  func addNavigationCommands(to menu: NSMenu) {
    func add(
      _ name: String, _ selector: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags
    ) {
      let item = menu.addItem(withTitle: name, action: selector, keyEquivalent: key)
      item.keyEquivalentModifierMask = modifiers
      item.target = self
    }
    add("Go Back", #selector(goBack), "-", .control)
    add("Go Forward", #selector(goForward), "-", [.control, .shift])
    menu.addItem(.separator())
    let f12 = String(UnicodeScalar(NSF12FunctionKey)!)
    add("Go to Definition", #selector(goToDefinition), f12, [])
    add("Go to Implementation", #selector(goToImplementation), f12, .option)
    add("Go to Type Definition", #selector(goToTypeDefinition), f12, .control)
    menu.addItem(.separator())
    let f8 = String(UnicodeScalar(NSF8FunctionKey)!)
    add("Next Problem", #selector(nextProblem), f8, [])
    add("Previous Problem", #selector(previousProblem), f8, .shift)
    add("Show Problems", #selector(toggleProblems), "m", [.command, .shift])
    add("Find All References", #selector(findReferences), f12, .shift)
    add("Next Reference", #selector(nextReference), f8, .option)
    add("Previous Reference", #selector(previousReference), f8, [.option, .shift])
    add("Show Last References", #selector(showLastReferences), "", [])
    menu.addItem(.separator())
    add("Go to Symbol in File", #selector(showDocumentSymbols), "o", [.command, .shift])
    add("Go to Symbol in Project", #selector(showWorkspaceSymbols), "t", .command)
    add("Show Hover", #selector(showHover), "k", [.command, .option])
  }
}

extension Workspace {
  func newDraft() throws {
    guard !hasProject, activeURL == nil else { return }
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(
      "edit-\(UUID())", isDirectory: true)
    try manager.createDirectory(
      at: folder, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    let url = folder.appendingPathComponent("Untitled.txt")
    do {
      let file = try writeNewFile("", to: url)
      draftURL = file.url
      load(.text(file), at: Position())
      focusEditor()
    } catch {
      removeTemporaryCopy(url)
      throw error
    }
  }

  private func promptForDraft(closing: Bool) -> Bool {
    guard !dialog else { return false }
    save()
    dialog = true
    defer { dialog = false }
    if closing {
      let alert = NSAlert()
      alert.messageText = "Save “Untitled” before closing?"
      alert.informativeText =
        "Choose where to keep your draft. Don’t Save deletes the temporary copy."
      alert.addButton(withTitle: "Save…")
      alert.addButton(withTitle: "Cancel")
      alert.addButton(withTitle: "Don’t Save").hasDestructiveAction = true
      switch alert.runModal() {
      case .alertFirstButtonReturn: break
      case .alertThirdButtonReturn:
        discardDraft()
        return true
      default: return false
      }
    }
    guard let url = chooseDestination() else { return false }
    do {
      try saveDraft(to: url)
      return true
    } catch {
      show(error)
      return false
    }
  }

  func discardDraft() {
    guard let draftURL else { return }
    load(nil, at: Position())
    self.draftURL = nil
    removeTemporaryCopy(draftURL)
  }

  private func removeTemporaryCopy(_ url: URL) {
    // Never recursively delete other files placed next to a draft.
    _ = unlink(url.path)
    _ = rmdir(url.deletingLastPathComponent().path)
  }

  func saveDraft(to url: URL) throws {
    guard let draftURL else { throw CocoaError(.fileNoSuchFile) }
    let folder = draftURL.deletingLastPathComponent().resolvingSymlinksInPath()
    guard !url.resolvingSymlinksInPath().pathComponents.starts(with: folder.pathComponents) else {
      throw CocoaError(.fileWriteInvalidFileName)
    }
    let file = try writeNewFile(editor.string, to: url)
    let caret = position
    discardDraft()
    changeRoot(url.deletingLastPathComponent())
    sidebar = true
    load(.text(file), at: caret)
    focusEditor()
  }
}

extension Workspace {
  func canManage(_ url: URL) -> Bool {
    hasProject && url != waitedFile && url != launchSession?.saved.url && unsupported == nil
  }

  private func prepareFileChange(_ url: URL) throws -> Bool {
    guard canManage(url), try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else { throw CocoaError(.fileWriteNoPermission) }
    if activeURL == url {
      guard finish(), activeURL == url else { return false }
    }
    return true
  }

  private func forgetFile(_ url: URL) {
    recentFiles.removeAll { $0 == url }
    navigation.remove(url)
    if projectHistory?.batch.files.contains(where: { $0.url == url }) == true {
      projectHistory = nil
    }
    refresh()
  }

  func renameFile(_ url: URL, to name: String) throws {
    guard name != url.lastPathComponent else { return }
    let destination = try child(named: name, in: url.deletingLastPathComponent())
    guard try prepareFileChange(url) else { return }
    try FileManager.default.moveItem(at: url, to: destination)
    forgetFile(url)
    if activeURL == url {
      let caret = position
      load(nil, at: Position())
      open(destination, at: caret)
    }
  }

  func trashFile(_ url: URL) throws {
    guard try prepareFileChange(url) else { return }
    try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    if activeURL == url { load(nil, at: Position()) }
    forgetFile(url)
  }

  func confirmTrash(_ url: URL) {
    let alert = NSAlert()
    alert.messageText = "Move “\(url.lastPathComponent)” to the Trash?"
    alert.informativeText = "You can restore it from the Trash in Finder."
    alert.addButton(withTitle: "Move to Trash").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do { try trashFile(url) } catch { show(error) }
  }

  private func child(named name: String, in folder: URL) throws -> URL {
    guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0")
    else { throw CocoaError(.fileWriteInvalidFileName) }
    return folder.appendingPathComponent(name)
  }

  func makeFolder(named name: String, in folder: URL) throws {
    let url = try child(named: name, in: folder)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    reveal(url)
    sidebar = true
    refresh()
  }

  func createFolder(in folder: URL) {
    let alert = NSAlert()
    alert.messageText = "New Folder"
    alert.informativeText = folder.path
    let field = NSTextField(string: "New Folder")
    field.frame.size = NSSize(width: 280, height: 24)
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    alert.addButton(withTitle: "Create")
    alert.addButton(withTitle: "Cancel")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    do { try makeFolder(named: field.stringValue, in: folder) } catch { show(error) }
  }
}
