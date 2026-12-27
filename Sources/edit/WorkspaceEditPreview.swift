import LanguageServer
import SwiftUI

struct EditExcerpt {
  let number: Int
  let context: String?
  let before: String
  let after: String

  static func lines(_ file: WorkspaceEdits.File) -> [Self] {
    let source = file.source as NSString
    let index = LineIndex(file.source)
    var groups: [(NSRange, [TextEditPlan.Change])] = []
    for change in file.plan.changes {
      let line = source.lineRange(for: change.range)
      if let last = groups.last, line.location < NSMaxRange(last.0) || line == last.0 {
        groups[groups.count - 1].0 = NSUnionRange(last.0, line)
        groups[groups.count - 1].1.append(change)
      } else {
        groups.append((line, [change]))
      }
    }
    return groups.map { range, changes in
      let text = source.substring(with: range)
      let result = NSMutableString(string: text)
      for change in changes.reversed() {
        let local = NSRange(
          location: change.range.location - range.location, length: change.range.length)
        result.replaceCharacters(in: local, with: change.text)
      }
      let previous =
        range.location > 0 && changes.contains(where: { $0.text.contains("\n") })
        ? source.substring(
          with: source.lineRange(for: NSRange(location: range.location - 1, length: 1))
        ).trimmingCharacters(in: .newlines) : nil
      return Self(
        number: index.position(range.location).line + 1, context: previous, before: text,
        after: result as String)
    }
  }
}

private struct FilePreview: View {
  let file: WorkspaceEdits.File
  let path: String
  let theme: Theme
  let size: Int
  @State var expanded: Bool
  var body: some View {
    DisclosureGroup(isExpanded: $expanded) {
      if expanded {
        let lines = EditExcerpt.lines(file)
        ForEach(lines.indices, id: \.self) { i in
          let line = lines[i]
          HStack(alignment: .top) {
            Text("\(line.number)").foregroundStyle(theme.muted).monospacedDigit()
            VStack(alignment: .leading, spacing: 4) {
              if let context = line.context { Text("  " + context).foregroundStyle(theme.muted) }
              Text("− " + line.before.trimmingCharacters(in: .newlines)).foregroundStyle(
                theme.error)
              Text("+ " + line.after.trimmingCharacters(in: .newlines)).foregroundStyle(
                theme.stringLiteral)
            }.font(Font(Typography.font(size))).fixedSize(horizontal: false, vertical: true)
            Spacer()
          }.padding(.vertical, 4)
        }
      }
    } label: {
      HStack {
        Text(path).bold().lineLimit(1).truncationMode(.middle)
        Spacer()
        Text("\(file.plan.changes.count)").foregroundStyle(theme.muted)
      }
    }.padding(8)
  }
}

private struct WorkspaceEditPreview: View {
  let batch: WorkspaceEdits
  let title: String
  let model: Workspace
  let finish: (Bool) -> Void
  @State private var failure: String?
  var body: some View {
    let theme = model.editor.diagnosticTheme
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.title2).bold()
      Text(
        "\(batch.files.reduce(0){$0+$1.plan.changes.count}) changes in \(batch.files.count) files"
      ).foregroundStyle(theme.muted)
      ForEach(batch.annotations.indices, id: \.self) { i in
        let note = batch.annotations[i]
        Text([note.label, note.description].compactMap { $0 }.joined(separator: " — "))
      }
      ScrollView {
        LazyVStack(alignment: .leading) {
          ForEach(batch.files, id: \.url) { file in
            FilePreview(
              file: file, path: model.search.path(file.url), theme: theme, size: model.fontSize,
              expanded: file.url == batch.files.first?.url)
            Divider()
          }
        }
      }
      if let failure { Text(failure).foregroundStyle(theme.warning) }
      HStack {
        Spacer()
        Button("Cancel") { finish(false) }.keyboardShortcut(.cancelAction)
        Button("Apply Changes") { finish(true) }.keyboardShortcut(.defaultAction).disabled(
          failure != nil)
      }
    }.padding(20).foregroundStyle(theme.text).background(theme.background).tint(theme.accent)
      .preferredColorScheme(.dark)
      .task {
        while !Task.isCancelled {
          do {
            try await Task.sleep(for: .milliseconds(500))
            try model.validate(batch)
            try await Task.detached { try batch.validateDisk() }.value
          } catch is CancellationError { return } catch {
            failure = error.localizedDescription
            return
          }
        }
      }
  }
}

extension Workspace {
  func review(_ edit: WorkspaceEdit, title: String) async throws {
    let batch = try await prepareEdits(edit)
    if batch.needsPreview {
      _ = try await review(batch, title: title)
    } else {
      try await applyEdits(batch)
    }
  }
  func review(_ batch: WorkspaceEdits, title: String) async throws -> Bool {
    guard let window = editor.window, window.attachedSheet == nil else {
      throw EditError.conflict
    }
    let sheet = NSPanel(
      contentRect: NSRect(
        x: 0, y: 0, width: min(770, window.frame.width * 0.88),
        height: min(550, window.frame.height * 0.8)), styleMask: [.titled, .resizable],
      backing: .buffered, defer: false)
    sheet.title = "Review Changes"
    sheet.contentMinSize = NSSize(width: 400, height: 260)
    sheet.contentView = NSHostingView(
      rootView: WorkspaceEditPreview(batch: batch, title: title, model: self) {
        [weak sheet, weak window] approved in
        if let sheet { window?.endSheet(sheet, returnCode: approved ? .OK : .cancel) }
      })
    pauseForReview()
    defer { resumeAfterReview() }
    let response = await withCheckedContinuation { continuation in
      window.beginSheet(sheet) { continuation.resume(returning: $0) }
    }
    guard response == .OK else { return false }
    try Task.checkCancellation()
    try await applyEdits(batch)
    return true
  }
}
