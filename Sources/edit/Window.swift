import AppKit
import Combine
import ImagePlugin
import PluginAPI
import SwiftUI

struct Editor: NSViewRepresentable {
  let editor: TextEditor
  let wrapLines: Bool
  let whitespace: WhitespaceMode

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.backgroundColor = editor.backgroundColor
    editor.isVerticallyResizable = true
    scroll.documentView = editor
    editor.configureWrapping(wrapLines, in: scroll)
    editor.watchViewport(scroll.contentView)
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    if editor.textContainer?.widthTracksTextView != wrapLines {
      editor.configureWrapping(wrapLines, in: scroll)
    }
    editor.whitespaceMode = whitespace
  }
}

struct HoverButton: ButtonStyle {
  var compact = false

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(.horizontal, compact ? 4 : 0)
      .frame(minWidth: compact ? 22 : nil, minHeight: compact ? 22 : nil)
      .contentShape(Rectangle())
      .modifier(HoverFeedback(pressed: configuration.isPressed))
  }
}

private struct SessionButton: ButtonStyle {
  let theme: Theme
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .fontWeight(.medium)
      .foregroundStyle(theme.background)
      .padding(.horizontal, 12).frame(height: 24)
      .background(theme.accent, in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle())
      .modifier(HoverFeedback(pressed: configuration.isPressed))
      .opacity(enabled ? 1 : 0.5)
  }
}

private struct HoverFeedback: ViewModifier {
  var pressed = false
  @State private var hovered = false
  @Environment(\.isEnabled) private var enabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func body(content: Content) -> some View {
    content
      .background(
        .white.opacity(enabled ? (pressed ? 0.16 : hovered ? 0.09 : 0) : 0),
        in: RoundedRectangle(cornerRadius: 8)
      )
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
      .onHover { hovered = $0 }
  }
}

private struct FontSizeControl: View {
  @ObservedObject var model: Workspace
  @State private var editing = false
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    if editing {
      TextField("\(model.fontSize)", text: $draft)
        .accessibilityLabel("Text Size in Points")
        .textFieldStyle(.plain).multilineTextAlignment(.center).frame(width: 38)
        .focused($focused)
        .onAppear {
          // Wait until AppKit has attached the new field to the window.
          DispatchQueue.main.async { focused = true }
        }
        .onSubmit { focused = false }
        .onExitCommand {
          draft = ""
          focused = false
        }
        .onChange(of: focused) {
          guard !focused else { return }
          if let size = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)) {
            model.resizeFont(to: size)
          }
          editing = false
        }
    } else {
      Button("\(model.fontSize) pt") {
        draft = ""
        editing = true
      }.help("Enter Text Size (10–36 pt). Reset with ⌘0")
    }
  }
}

struct EditWindow: View {
  @ObservedObject var model: Workspace
  @AppStorage("sidebarLeft", store: Preferences.shared) var left = false
  @AppStorage("theme", store: Preferences.shared) var theme: Theme =
    .icy
  @AppStorage("wrapLines", store: Preferences.shared) private var wrapLines = true
  @AppStorage("showWhitespace", store: Preferences.shared) private var whitespace: WhitespaceMode =
    .selection

  let toolbar: ProjectToolbar
  let closeWindow: () -> Void
  let cancelSession: () -> Void
  @AppStorage("markdownRemoteImages", store: Preferences.shared) private var remoteImages = false
  private var pluginContext: PluginContext {
    var context = PluginContext(fontSize: model.fontSize, accent: theme.accent)
    context.file = model.activeURL
    context.root = model.root
    context.fragment = model.previewFragment
    context.remoteImages = remoteImages
    context.background = theme.background
    context.text = theme.text
    context.muted = theme.muted
    context.warning = theme.warning
    if theme == .monochromator {
      context.valueColor = theme.atom
      context.numberColor = theme.number
    }
    context.stringLiteral = theme.stringLiteral
    context.highlight = { [registry = model.registry] language, code in
      guard let syntax = registry.embeddedSyntax[language] else { return [] }
      return registry.highlights(for: code, using: syntax)
    }
    context.openFile = { [weak model] url, fragment in
      model?.openPreviewLink(url, fragment: fragment)
    }
    return context
  }
  @State private var askTrust = false
  @State var go = false
  @State var location = ""
  let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        if model.hasProject && left && model.sidebar {
          tree
        }
        GeometryReader { area in
          VStack(spacing: 0) {
            ZStack {
              theme.background
              if let url = model.unsupported {
                UnsupportedFile(url: url, theme: theme, model: model).id(url)
              } else if let page = model.raw {
                ByteViewer(page: page, theme: theme, model: model)
                  .id(page.url)
              } else if let viewer = model.viewer {
                viewer.view(pluginContext).id(viewer.url)
              } else if model.showingPreview, let provider = model.language?.preview {
                provider.preview(source: model.editor.string, context: pluginContext)
                  .id(model.activeURL)
              } else if model.document != nil {
                Editor(editor: model.editor, wrapLines: wrapLines, whitespace: whitespace)
              } else if !model.hasProject {
                welcome
              } else {
                VStack(spacing: 18) {
                  Image(systemName: "folder").font(.system(size: 44, weight: .light))
                    .foregroundStyle(
                      theme.accent)
                  Text(model.root.lastPathComponent).font(.title2.weight(.semibold))
                  HStack(spacing: 12) {
                    Button(action: toolbar.find) {
                      Label("Find File", systemImage: "magnifyingglass")
                    }
                    .help("Find File (⌘P)")
                    Button(action: model.create) {
                      Label("New File", systemImage: "square.and.pencil")
                    }
                    .help("New File (⌘N)")
                  }.controlSize(.large).buttonStyle(.bordered)
                }
              }
            }.frame(minHeight: 150)
            if model.problemsVisible {
              ProblemsPanel(model: model, theme: theme, available: area.size.height)
            }
          }
        }
        if model.hasProject && !left && model.sidebar {
          tree
        }
      }
      if let launch = model.launchSession {
        Divider()
        sessionBar(launch.configuration)
      }
      footer
    }
    .environmentObject(model.imageControls)
    .frame(minWidth: 800, minHeight: 500)
    .background(theme.background.ignoresSafeArea())
    .foregroundStyle(theme.text)
    .font(.system(size: 13))
    .buttonStyle(HoverButton())
    .tint(theme.accent)
    .preferredColorScheme(.dark)
    .onChange(of: theme, initial: true) { model.editor.apply(theme) }
    .onReceive(tick) { _ in
      model.checkDisk()
      model.checkTools()
    }
    .onChange(of: model.shouldOfferTrust, initial: true) {
      askTrust = model.shouldOfferTrust
    }
    .alert("Trust this project?", isPresented: $askTrust) {
      Button("Stay Restricted", role: .cancel) { model.trust.asked = true }
      Button("Trust Until Closed") { model.trustProject() }
      if model.trust.identity?.remember == true {
        Button("Always Trust This Project") { model.trustProject(remember: true) }
      }
    } message: {
      Text(
        model.root.path
          + "\n\nShell profiles, environment managers, language servers, formatters and commands can run project code with your permissions, access files and use the network."
      )
    }
    .onChange(of: model.hasProject) { if model.hasProject { toolbar.showProject() } }
    .onChange(of: treeFocus) {
      model.focusedFolder = treeFocus.flatMap { url in
        model.entries.first(where: { $0.url == url && $0.folder })?.url
      }
    }
    .onChange(of: left) { toolbar.updateSidebar() }
    .onChange(of: model.sidebar) { toolbar.updateSidebar() }
    .overlay(alignment: .top) { SearchResults(search: model.search, theme: theme).padding(.top, 4) }
    .overlay {
      if let selection = model.recentSelection {
        RecentFiles(model: model, selection: selection, theme: theme)
      }
    }
  }
  private var welcome: some View {
    VStack(spacing: 22) {
      Image(systemName: "square.and.pencil").font(.system(size: 44, weight: .light))
        .foregroundStyle(theme.accent)
      Text("Just edit what you want.").font(.system(size: 34, weight: .semibold))
        .foregroundStyle(theme.prominent)
      HStack(spacing: 12) {
        Button(action: model.create) {
          HStack(spacing: 14) {
            Label("New File", systemImage: "doc.badge.plus")
            Text("⌘N").opacity(0.75)
          }.foregroundStyle(theme.background)
            .padding(.horizontal, 16).frame(height: 36)
            .background(theme.accent, in: RoundedRectangle(cornerRadius: 9))
        }
        Button(action: model.chooseProject) {
          HStack(spacing: 14) {
            Label("Open File…", systemImage: "folder")
            Text("⌘O").foregroundStyle(theme.muted)
          }.padding(.horizontal, 16).frame(height: 36)
            .background(theme.result, in: RoundedRectangle(cornerRadius: 9))
        }
      }.fontWeight(.medium)
    }
  }

  @FocusState private var treeFocus: URL?
  @State private var renaming: URL?

  @ViewBuilder private func folderMenu(_ folder: URL) -> some View {
    Button("New File…", systemImage: "doc.badge.plus") { model.create(in: folder) }
    Button("New Folder…", systemImage: "folder.badge.plus") { model.createFolder(in: folder) }
  }

  var visible: [Entry] {
    model.entries.filter { entry in
      var path = entry.url.deletingLastPathComponent()
      while path.pathComponents.count > model.root.pathComponents.count {
        if !model.expanded.contains(path) { return false }
        path = path.deletingLastPathComponent()
      }
      return true
    }
  }
  var tree: some View {
    VStack(spacing: 0) {
      HStack {
        Image(systemName: "folder.fill").foregroundStyle(theme.accent)
        Text(model.root.lastPathComponent).font(.system(size: 14, weight: .semibold)).lineLimit(1)
        Spacer()
        Button(action: model.refresh) { Image(systemName: "arrow.clockwise") }.buttonStyle(
          HoverButton(compact: true)
        ).help("Refresh Files")

      }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 5)
        .contentShape(Rectangle()).contextMenu { folderMenu(model.root) }
      ScrollViewReader { proxy in
        GeometryReader { viewport in
          ScrollView {
            VStack(spacing: 0) {
              treeRows
              if model.activeURL != nil {
                Button(action: model.closeFile) {
                  Color.clear
                    .frame(minHeight: 0, idealHeight: 0, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close File")
                .help("Close File")
              }
            }
            .frame(minHeight: viewport.size.height, alignment: .top)
          }
        }.onChange(of: model.activeURL) {
          if let url = model.activeURL { proxy.scrollTo(url) }
        }
      }
    }.frame(width: 252)
      .background(theme.panel, in: RoundedRectangle(cornerRadius: 20))
      .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(theme.border) }
      .padding(.horizontal, 10).padding(.top, 4)
  }
  private var treeRows: some View {
    LazyVStack(spacing: 1) {
      ForEach(visible) { entry in
        let active = entry.url == model.activeURL
        if renaming == entry.url {
          FileNameField(url: entry.url) { name in
            renaming = nil
            guard let name else { return }
            do { try model.renameFile(entry.url, to: name) } catch { model.show(error) }
          }.padding(.leading, CGFloat(min(entry.depth, 7)) * 13 + 27).frame(height: 30)
        } else {
          treeButton(entry, active: active)
            .focusable()
            .focused($treeFocus, equals: entry.url)
            .onKeyPress(.return) {
              guard !entry.folder, model.canManage(entry.url) else { return .ignored }
              renaming = entry.url
              return .handled
            }
            .onKeyPress(keys: [.delete, .deleteForward], phases: .down) { press in
              guard press.modifiers == .command, !entry.folder, model.canManage(entry.url) else {
                return .ignored
              }
              model.confirmTrash(entry.url)
              return .handled
            }
            .contextMenu {
              if entry.folder {
                folderMenu(entry.url)
              } else {
                Button("Rename", systemImage: "pencil") { renaming = entry.url }
                  .disabled(!model.canManage(entry.url))
                Button("Move to Trash", systemImage: "trash", role: .destructive) {
                  model.confirmTrash(entry.url)
                }.disabled(!model.canManage(entry.url))
              }
            }.id(entry.id)
        }
      }
    }.padding(7)
  }
  private func treeButton(_ entry: Entry, active: Bool) -> some View {
    Button {
      treeFocus = entry.url
      if entry.folder {
        if !model.expanded.insert(entry.url).inserted { model.expanded.remove(entry.url) }
      } else {
        model.open(entry.url, focus: false)
      }
    } label: {
      HStack(spacing: 7) {
        Image(
          systemName: model.expanded.contains(entry.url)
            ? "chevron.down" : "chevron.right"
        ).font(.caption).frame(width: 10).opacity(entry.folder ? 1 : 0)
        if entry.folder {
          Image(systemName: "folder.fill").foregroundStyle(theme.accent)
        } else {
          FileIcon(name: entry.name)
        }
        Text(entry.name).fontWeight(active ? .semibold : .regular).lineLimit(1)
          .truncationMode(.middle)
        let count = model.languageService.problems.count(entry.url)
        if count.errors + count.warnings > 0 {
          Spacer(minLength: 0)
          HStack(spacing: 6) {
            if count.errors > 0 {
              Label(String(count.errors), systemImage: "xmark.circle")
                .foregroundStyle(theme.error)
            }
            if count.warnings > 0 {
              Label(String(count.warnings), systemImage: "exclamationmark.triangle")
                .foregroundStyle(theme.warning)
            }
          }.font(.system(size: 12, weight: .medium)).monospacedDigit()
            .fixedSize().padding(.trailing, 8)
        }
      }.padding(.leading, CGFloat(min(entry.depth, 7)) * 13 + 10).frame(
        maxWidth: .infinity, minHeight: 30, alignment: .leading
      )
      .foregroundStyle(active ? theme.prominent : theme.text).background {
        if active {
          RoundedRectangle(cornerRadius: 8).fill(theme.result)
            .overlay(alignment: .leading) {
              Capsule().fill(theme.accent).frame(width: 3, height: 16).padding(.leading, 3)
            }
        }
      }.contentShape(Rectangle())
    }.help(
      entry.folder
        ? (model.expanded.contains(entry.url) ? "Collapse " : "Expand ") + entry.path
        : entry.path
    )
  }
  private func sessionBar(_ configuration: FormatManifest.Session) -> some View {
    HStack(spacing: 10) {
      Text(configuration.title).fontWeight(.semibold).lineLimit(1)
      Spacer()
      if model.atLaunchFile {
        ForEach(configuration.actions, id: \.self) { action in
          switch action {
          case .save:
            Button("Save") { model.saveExplicitly() }.help("Save (⌘S)")
          case .closeFile:
            Button("Close File", action: model.closeFile)
          case .cancel:
            Button("Cancel", action: cancelSession).help("Cancel \(configuration.title) (⌘.)")
          case .saveAndClose:
            Button("Save & Close", action: closeWindow)
              .buttonStyle(SessionButton(theme: theme))
              .disabled(model.warning != nil).help("Save & Close (⌘W)")
          }
        }
      } else {
        if configuration.actions.contains(.cancel) {
          Button("Cancel", action: cancelSession).help("Cancel \(configuration.title) (⌘.)")
        }
        Button("Return to File", action: model.returnToFile)
          .buttonStyle(SessionButton(theme: theme))
      }
    }
    .buttonStyle(.bordered)
    .padding(.horizontal, 14).frame(minHeight: 44)
    .background(theme.accent.opacity(0.05))
  }

  var footer: some View {
    HStack(spacing: 12) {
      if model.isDraft {
        Text("Untitled")
        Button(action: model.closeFile) { Image(systemName: "xmark") }.help("Close File")
        Button(action: model.saveExplicitly) {
          Label("Temporary copy", systemImage: "doc.badge.clock")
        }.foregroundStyle(theme.accent).help("Save As… (⌘S)")
      } else if model.hasProject {
        if let url = model.activeURL {
          FileIcon(name: url.lastPathComponent)
        } else {
          Image(systemName: "folder").foregroundStyle(.secondary)
        }
        Button {
          model.showRecentFiles()
        } label: {
          HStack(spacing: 4) {
            Text(model.path).lineLimit(1).truncationMode(.middle)
            if model.recentFiles.contains(where: { $0 != model.activeURL }) {
              Image(systemName: "chevron.down").font(.caption)
            }
          }
        }.help("Recent Files (⌃Tab)")
        Button {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString((model.activeURL ?? model.root).path, forType: .string)
        } label: {
          Image(systemName: "doc.on.doc")
        }.help("Copy Absolute Path")
        if model.activeURL != nil && !model.atLaunchFile {
          Button(action: model.closeFile) { Image(systemName: "xmark") }
            .accessibilityLabel("Close File").help("Close File")
        }
      }
      Spacer()
      if model.canPreview {
        Picker("View", selection: Binding(get: { model.showingPreview }, set: model.switchView)) {
          Text("Source").tag(false)
          Text("Preview").tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
        .help(model.showingPreview ? "Show Source (⇧⌘V)" : "Show Preview (⇧⌘V)")
      }
      if model.showingImage {
        ImageTools(model.imageControls, raster: model.viewer != nil)
      } else {
        HStack(spacing: 1) {
          Button {
            model.resizeFont(by: -1)
          } label: {
            Image(systemName: "minus")
          }
          .disabled(model.fontSize == Typography.range.lowerBound).help("Smaller Text (⌘−)")
          FontSizeControl(model: model)
          Button {
            model.resizeFont(by: 1)
          } label: {
            Image(systemName: "plus")
          }
          .disabled(model.fontSize == Typography.range.upperBound).help("Larger Text (⌘+)")
        }.fixedSize().monospacedDigit().padding(.horizontal, 3).frame(height: 26).panelGlass(
          radius: 13)
      }
      Menu {
        Picker("Theme", selection: $theme) {
          ForEach(Theme.allCases, id: \.self) { value in
            Text(value.rawValue).tag(value)
          }
        }.pickerStyle(.inline)
      } label: {
        Label(theme.rawValue, systemImage: "paintpalette").foregroundStyle(theme.accent)
      }.menuStyle(.borderlessButton).fixedSize().modifier(HoverFeedback()).help("Change Theme")
      if model.unsupported != nil {
        Circle().fill(theme.accent).frame(width: 7, height: 7)
        Text("Unsupported")
      } else if model.raw != nil {
        Label("Read Only", systemImage: "lock")
        Circle().fill(theme.accent).frame(width: 7, height: 7)
        Text("Raw Bytes")
        if model.canReturnToText {
          Button("Back to Text", action: model.returnToText).foregroundStyle(theme.accent)
        }
        if model.canReturnToImage, let url = model.raw?.url {
          Button("Back to Image") { model.open(url) }.foregroundStyle(theme.accent)
        }
      } else if let viewer = model.viewer {
        Label("Read Only", systemImage: "lock")
        Text(viewer.format.manifest.name)
        if model.showingImage {
          Button("View Raw Bytes") { model.viewBytes() }.foregroundStyle(theme.accent)
        }
      } else if model.warning != nil {
        Button("Saving paused · Review") { model.resolve() }.foregroundStyle(theme.warning).help(
          "Review Unsaved Changes")
      } else if model.dirty {
        Button("Save") { model.saveExplicitly() }.foregroundStyle(theme.accent).help("Save (⌘S)")
      }
      if let message = model.formattingStatus ?? model.navigationMessage {
        Text(message).foregroundStyle(theme.muted).lineLimit(1).help(message)
      }
      if let warning = model.tools?.environmentWarning {
        Button {
          toolbar.settings.show(.tools)
        } label: {
          Label("mise", systemImage: "exclamationmark.triangle").fixedSize()
        }
        .foregroundStyle(theme.warning)
        .help(warning)
        .accessibilityLabel(warning)
      }
      let count = model.languageService.problems.totals
      if count.total > 0 || model.canSave {
        Button(action: model.toggleProblems) {
          HStack(spacing: 6) {
            Label(String(count.errors), systemImage: "xmark.circle").foregroundStyle(
              count.errors > 0 ? theme.error : theme.muted)
            Label(String(count.warnings), systemImage: "exclamationmark.triangle").foregroundStyle(
              count.warnings > 0 ? theme.warning : theme.muted)
          }
        }.help("Show Problems (⌘⇧M)")
      }
      if model.canSave {
        if !model.showingPreview {
          IndentationMenu(model: model)
          Button("\(model.position.line):\(model.position.column)") {
            location = ""
            go = true
          }
          .help("Go to Line and Column").popover(isPresented: $go) {
            TextField("Line:column", text: $location).frame(width: 160).padding().onSubmit {
              let parts = location.split(separator: ":").compactMap { Int($0) }
              if let line = parts.first {
                model.jump(Position(line: line, column: parts.count > 1 ? parts[1] : 1))
                go = false
              }
            }
          }
        }
        if model.languageService.selected != nil {
          Circle().fill(
            model.languageService.ready
              ? theme.atom
              : [.starting, .restarting].contains(model.languageService.state)
                ? theme.muted : theme.warning
          )
          .frame(width: 7, height: 7).help(
            model.languageService.guidance ?? model.languageService.status)
        }
        Menu {
          Picker(
            "Language",
            selection: Binding(
              get: { model.language?.manifest.id },
              set: { id in
                model.selectLanguage(model.registry.languages.first { $0.manifest.id == id })
              }
            )
          ) {
            Text("Unknown").tag(nil as String?)
            ForEach(model.registry.languages, id: \.manifest.id) { format in
              Text(format.manifest.name).tag(Optional(format.manifest.id))
            }
          }.pickerStyle(.inline)
          Divider()
          if model.trust.permit == nil {
            Button("Trust Project…") { askTrust = true }
          } else {
            Button("Revoke Project Trust") {
              if let path = model.trust.identity?.path { model.trust.forget(path) }
            }
          }
          if let settings = model.toolSettings {
            ToolMenu(model: model, settings: settings) { toolbar.settings.show(.tools) }
          }
          if let registry = model.formatters {
            FormatterPicker(model: model, registry: registry)
            if let server = model.languageService.selected {
              Text(server.name + " · " + model.languageService.status)
              if let guidance = model.languageService.guidance {
                Text(guidance)
                Button("Server Details…") { toolbar.settings.show(.tools) }
              }
              if model.languageService.state != .unavailable {
                Button("Restart Server", action: model.languageService.restart)
                  .disabled(model.languageService.state == .restarting)
              }
            }
            Button("Formatting Settings…") { toolbar.settings.show(.formatting) }
            Button("Language Server Settings…") { toolbar.settings.show(.servers) }
            Divider()
          }
          if model.hasLanguageOverride {
            Button("Reset to Automatic", action: model.resetLanguage)
          }
          Button("Raw Bytes") { model.viewBytes() }
        } label: {
          Text(model.language?.manifest.name ?? "Unknown")
        }.menuStyle(.borderlessButton).fixedSize().modifier(HoverFeedback()).help("Select Language")
      }
    }.buttonStyle(HoverButton(compact: true)).font(.system(size: 12)).padding(.horizontal, 16)
      .frame(height: 42)
  }
}

extension View {
  @ViewBuilder func panelGlass(radius: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    if #available(macOS 26, *) {
      glassEffect(.regular, in: shape)
    } else {
      background(.regularMaterial, in: shape)
    }
  }
}
