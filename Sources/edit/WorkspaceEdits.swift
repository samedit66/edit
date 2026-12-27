import AppKit
import LanguageServer

struct RefactorError: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

struct WorkspaceEdits: Sendable {
  struct File: Sendable {
    let before: Document
    let source: String
    let after: Document
    let plan: TextEditPlan
    var url: URL { before.url }
  }
  let root: URL
  let files: [File]
  let annotations: [WorkspaceEdit.Annotation]
  let revision: Int
  let origin: URL
  var local: Bool {
    files.count == 1 && files.first?.url.standardizedFileURL == origin.standardizedFileURL
  }
  var needsPreview: Bool { !local || annotations.contains { $0.needsConfirmation == true } }

  static func checked(_ url: URL, root: URL) throws -> URL {
    let path = url.standardizedFileURL
    let resolved = path.resolvingSymlinksInPath()
    guard resolved.pathComponents.starts(with: root.resolvingSymlinksInPath().pathComponents),
      resolved.path == path.path,
      try path.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else { throw RefactorError("Unsupported file or outside project: \(url.path)") }
    return path
  }
  static func prepare(
    _ edit: WorkspaceEdit, root: URL, active: Document, draft: String,
    revision: Int, registry: ExtensionRegistry
  ) throws -> Self {
    var files = [File]()
    var seen = Set<URL>()
    for item in edit.files {
      try Task.checkCancellation()
      let url = try checked(item.url, root: root)
      guard seen.insert(url).inserted else {
        throw RefactorError("Repeated file edit: \(url.path)")
      }
      let current = url == active.url.standardizedFileURL
      if let version = item.version, !current || version != revision { throw EditError.conflict }
      let file = current ? active : try Document(url, registry: registry)
      let source = current ? draft : file.text
      guard let plan = TextEditPlan(item.edits, in: source) else {
        throw RefactorError("Invalid edits: \(url.path)")
      }
      let result = plan.applying(to: source)
      if result.utf8.elementsEqual(source.utf8) { continue }
      files.append(
        File(before: file, source: source, after: try file.replacingText(result), plan: plan))
    }
    guard !files.isEmpty else { throw RefactorError("No changes") }
    let value = Self(
      root: root, files: files.sorted { $0.url.path < $1.url.path },
      annotations: edit.annotations.values.sorted { $0.label < $1.label }, revision: revision,
      origin: active.url)
    try value.validateDisk()
    return value
  }

  private func check(_ file: File, expected: Data) throws {
    let path = try Self.checked(file.url, root: root)
    guard try Data(contentsOf: path) == expected else {
      throw RefactorError("File changed: \(path.path)")
    }
    guard FileManager.default.isWritableFile(atPath: path.path) else {
      throw RefactorError("Read-only file: \(path.path)")
    }
  }
  func validateDisk() throws {
    for file in files { try check(file, expected: file.before.original) }
  }

  // Never overwrite someone else's change during rollback.
  func write(beforeWrite: (Int) throws -> Void = { _ in }) throws {
    try validateDisk()
    var saved = [File]()
    do {
      for (index, file) in files.enumerated() {
        try beforeWrite(index)
        try check(file, expected: file.before.original)
        try file.after.original.write(to: file.url, options: .atomic)
        saved.append(file)
      }
    } catch {
      var failed = [String]()
      for file in saved.reversed() {
        do {
          try check(file, expected: file.after.original)
          try file.before.original.write(to: file.url, options: .atomic)
        } catch { failed.append(file.url.path) }
      }
      if !failed.isEmpty {
        throw RefactorError("Could not restore files:\n" + failed.joined(separator: "\n"))
      }
      throw error
    }
  }
}

extension Workspace {
  func prepareEdits(_ edit: WorkspaceEdit) async throws -> WorkspaceEdits {
    guard let active = document, canRefactor else { throw EditError.conflict }
    let revision = languageService.revision
    let job = Task.detached(priority: .userInitiated) { [root, registry, draft = editor.string] in
      try WorkspaceEdits.prepare(
        edit, root: root, active: active, draft: draft, revision: revision, registry: registry)
    }
    let prepared = try await withTaskCancellationHandler {
      try await job.value
    } onCancel: {
      job.cancel()
    }
    try Task.checkCancellation()
    try validate(prepared)
    return prepared
  }

  func validate(_ batch: WorkspaceEdits) throws {
    guard canRefactor, batch.root == root, batch.origin == document?.url,
      batch.revision == languageService.revision
    else { throw EditError.conflict }
    if let current = batch.files.first(where: {
      $0.url.standardizedFileURL == document?.url.standardizedFileURL
    }),
      !editor.string.utf8.elementsEqual(current.source.utf8)
    {
      throw EditError.conflict
    }
  }

  func applyEdits(_ batch: WorkspaceEdits) throws {
    try validate(batch)
    if batch.local, let file = batch.files.first {
      try batch.validateDisk()
      let offset = file.plan.position(editor.selectedRange().location)
      editor.completions.dismiss(reset: true)
      guard
        editor.applyTextChanges(file.plan.changes, selection: NSRange(location: offset, length: 0))
      else {
        throw RefactorError("Cannot edit this document")
      }
    } else {
      try commitProjectEdits(batch)
      projectHistory = WorkspaceEditHistory(batch: batch)
    }
  }
}
