import LanguageServer
import SwiftUI

struct EditExcerpt {
  let number: Int
  let context: String?
  let before: String
  let after: String
  let removed: [NSRange]
  let inserted: [NSRange]

  static func lines(_ file: WorkspaceEdits.File) -> [Self] {
    lines(file.source, plan: file.plan)
  }

  static func lines(_ value: String, plan: TextEditPlan) -> [Self] {
    let source = value as NSString
    let index = LineIndex(value)
    var groups: [(NSRange, [TextEditPlan.Change])] = []
    for change in plan.changes {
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
      var removed = [NSRange]()
      var inserted = [NSRange]()
      var result = ""
      var cursor = range.location
      for change in changes {
        result += source.substring(
          with: NSRange(location: cursor, length: change.range.location - cursor))
        removed.append(
          NSRange(location: change.range.location - range.location, length: change.range.length))
        inserted.append(NSRange(location: result.utf16.count, length: change.text.utf16.count))
        result += change.text
        cursor = NSMaxRange(change.range)
      }
      result += source.substring(
        with: NSRange(location: cursor, length: NSMaxRange(range) - cursor))
      let previous =
        range.location > 0 && changes.contains(where: { $0.text.contains(where: \.isNewline) })
        ? source.substring(
          with: source.lineRange(for: NSRange(location: range.location - 1, length: 1))
        ).trimmingCharacters(in: .newlines) : nil
      return Self(
        number: index.position(range.location).line + 1, context: previous, before: text,
        after: result, removed: removed, inserted: inserted)
    }
  }

  func display(adding: Bool, color: Color) -> AttributedString {
    let source = (adding ? after : before) as NSString
    let ranges = adding ? inserted : removed
    var result = AttributedString()
    var cursor = 0
    for range in ranges {
      result += AttributedString(
        source.substring(with: NSRange(location: cursor, length: range.location - cursor)))
      var value = source.substring(with: range)
      if value.allSatisfy(\.isWhitespace) {
        value = value.replacingOccurrences(of: " ", with: "·").replacingOccurrences(
          of: "\t", with: "⇥")
      }
      if value.contains(where: \.isNewline) {
        value = value.map { character in
          switch character {
          case "\r\n": "␍↵\n"
          case "\r": "␍\n"
          case "\n": "↵\n"
          default: String(character)
          }
        }.joined()
      }
      var marked = AttributedString(value)
      marked.foregroundColor = color
      marked.backgroundColor = color.opacity(0.16)
      result += marked
      cursor = NSMaxRange(range)
    }
    result += AttributedString(source.substring(from: cursor))
    if result.characters.last?.isNewline == true { result.characters.removeLast() }
    return result
  }
}

private struct ExcerptView: View {
  let line: EditExcerpt
  let theme: Theme
  let size: Int

  private func row(adding: Bool) -> some View {
    let color = adding ? theme.stringLiteral : theme.error
    return HStack(alignment: .top, spacing: 6) {
      Text(adding ? "+" : "−").foregroundStyle(color)
      Text(line.display(adding: adding, color: color))
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  var body: some View {
    HStack(alignment: .top) {
      Text(String(line.number)).foregroundStyle(theme.muted).monospacedDigit()
        .frame(minWidth: 32, alignment: .trailing)
      VStack(alignment: .leading, spacing: 4) {
        if let context = line.context { Text("  " + context).foregroundStyle(theme.muted) }
        row(adding: false)
        row(adding: true)
      }.font(Font(Typography.font(size)))
    }.padding(.vertical, 4)
  }
}

private struct WorkspaceEditPreview: View {
  let batch: WorkspaceEdits
  let title: String
  let model: Workspace
  @State private var failure: String?
  @State var expanded: Set<URL>
  let finish: (Bool) -> Void
  var body: some View {
    let theme = model.editor.diagnosticTheme
    VStack(alignment: .leading, spacing: 12) {
      Text(title).font(.title2).bold().lineLimit(2).help(title)
      HStack {
        let count = batch.files.reduce(0) { $0 + $1.plan.changes.count }
        let files = batch.files.count
        Text(
          "\(count) \(count == 1 ? "change" : "changes") in \(files) \(files == 1 ? "file" : "files")"
        )
        .foregroundStyle(theme.muted)
        Spacer()
        Button("Expand All") { expanded = Set(batch.files.map(\.url)) }
          .disabled(expanded.count == files)
        Button("Collapse All") { expanded.removeAll() }.disabled(expanded.isEmpty)
      }.controlSize(.small)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 6, pinnedViews: [.sectionHeaders]) {
          ForEach(batch.annotations.indices, id: \.self) { i in
            let note = batch.annotations[i]
            Text([note.label, note.description].compactMap { $0 }.joined(separator: " — "))
          }
          ForEach(batch.files, id: \.url) { file in
            let open = expanded.contains(file.url)
            let path = model.search.path(file.url)
            Section {
              if open {
                let lines = EditExcerpt.lines(file)
                ForEach(lines.indices, id: \.self) { i in
                  ExcerptView(line: lines[i], theme: theme, size: model.fontSize)
                }
              }
            } header: {
              Button {
                if open { expanded.remove(file.url) } else { expanded.insert(file.url) }
              } label: {
                HStack {
                  Image(systemName: open ? "chevron.down" : "chevron.right").frame(width: 14)
                  Text(path).bold().lineLimit(1).truncationMode(.middle)
                  Spacer()
                  Text(String(file.plan.changes.count)).foregroundStyle(theme.muted)
                }.padding(8).background(theme.background).contentShape(Rectangle())
              }.buttonStyle(.plain).help(path).accessibilityValue(open ? "Expanded" : "Collapsed")
                .overlay(alignment: .bottom) { Divider() }
            }
          }
        }.padding(.trailing, 12)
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
      rootView: WorkspaceEditPreview(
        batch: batch, title: title, model: self, expanded: Set(batch.files.prefix(1).map(\.url))
      ) {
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
