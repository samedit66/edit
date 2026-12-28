import SwiftUI

struct RecentSelection {
  let files: [URL]
  var index: Int
  var releaseToOpen: Bool

  mutating func move(_ step: Int) {
    index = (index + step + files.count) % files.count
  }
}

extension Workspace {
  func showRecentFiles(holdingControl: Bool = false, reverse: Bool = false) {
    let files = recentFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
    guard let first = files.firstIndex(where: { $0 != activeURL }) else { return }
    editor.completions.dismiss()
    editor.cancelNavigation()
    search.clear()
    recentSelection = RecentSelection(
      files: files, index: reverse ? files.count - 1 : first, releaseToOpen: holdingControl)
  }

  func chooseRecent(_ url: URL) {
    recentSelection = nil
    guard url != activeURL else { return }
    guard FileManager.default.fileExists(atPath: url.path) else {
      notice("File no longer available")
      return
    }
    open(url)
  }

  func handleRecentKey(_ code: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
    let control = modifiers.contains(.control)
    let tab = code == 48 && control && modifiers.isDisjoint(with: [.command, .option])
    if recentSelection == nil {
      guard tab, !editor.hasMarkedText() else { return false }
      showRecentFiles(holdingControl: true, reverse: modifiers.contains(.shift))
      return true
    }
    switch code {
    case 53: recentSelection = nil
    case 48:
      if tab { recentSelection?.releaseToOpen = true }
      recentSelection?.move(modifiers.contains(.shift) ? -1 : 1)
    case 125: recentSelection?.move(1)
    case 126: recentSelection?.move(-1)
    case 36, 76: acceptRecent()
    default:
      if modifiers.contains(.command) {
        recentSelection = nil
        return false
      }
    }
    return true
  }

  func acceptRecent() {
    if let selection = recentSelection { chooseRecent(selection.files[selection.index]) }
  }
}

// Keep event handling scoped to the project window, including when the sidebar has focus.
final class ProjectWindow: NSWindow {
  weak var workspace: Workspace?

  override func sendEvent(_ event: NSEvent) {
    if let workspace, attachedSheet == nil {
      if event.type == .leftMouseDown, event.locationInWindow.y > contentLayoutRect.maxY,
        workspace.recentSelection != nil
      {
        workspace.recentSelection = nil
      }
      if event.type == .keyDown, event.keyCode == 53, workspace.editor.diagnosticTip != nil {
        workspace.editor.hideDiagnostic()
        return
      }
      if event.type == .keyDown,
        workspace.handleRecentKey(event.keyCode, modifiers: event.modifierFlags)
      {
        return
      }
      if event.type == .flagsChanged, !event.modifierFlags.contains(.control),
        workspace.recentSelection?.releaseToOpen == true
      {
        workspace.acceptRecent()
      }
    }
    super.sendEvent(event)
  }
}

struct RecentFiles: View {
  let model: Workspace
  let selection: RecentSelection
  let theme: Theme

  var body: some View {
    ZStack {
      Color.black.opacity(0.14).ignoresSafeArea().onTapGesture { model.recentSelection = nil }
      VStack(spacing: 10) {
        HStack {
          Text("Recent Files").font(.headline)
          Spacer()
          Text("⌃ Tab").foregroundStyle(theme.muted)
        }
        ScrollViewReader { reader in
          ScrollView {
            VStack(spacing: 2) {
              ForEach(selection.files.indices, id: \.self) { i in
                let url = selection.files[i]
                let folder = url.deletingLastPathComponent()
                Button {
                  model.chooseRecent(url)
                } label: {
                  HStack(spacing: 12) {
                    FileIcon(name: url.lastPathComponent)
                    VStack(alignment: .leading, spacing: 2) {
                      Text(url.lastPathComponent).fontWeight(.medium)
                      Text(
                        folder.path == model.root.path
                          ? model.root.lastPathComponent : model.search.path(folder)
                      )
                      .font(.caption).foregroundStyle(theme.muted)
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if url == model.activeURL { Text("Current").foregroundStyle(theme.muted) }
                    if i == selection.index { Image(systemName: "return") }
                  }.padding(.horizontal, 12).frame(height: 46).contentShape(Rectangle())
                    .background(
                      i == selection.index ? theme.result : Color.clear,
                      in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(.plain).id(i)
              }
            }
          }.frame(height: CGFloat(min(selection.files.count, 6)) * 48)
            .onChange(of: selection.index, initial: true) { reader.scrollTo(selection.index) }
        }
        Divider()
        HStack {
          Text("↑ ↓  Navigate")
          Spacer()
          Text(selection.releaseToOpen ? "Release ⌃ to open" : "↩  Open")
          Spacer()
          Text("Esc  Cancel")
        }.font(.caption).foregroundStyle(theme.muted)
      }.padding(16).frame(width: 440).background(
        theme.background, in: RoundedRectangle(cornerRadius: 16)
      )
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.muted.opacity(0.45)))
      .foregroundStyle(theme.text).shadow(radius: 16)
    }
  }
}
