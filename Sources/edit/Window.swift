import AppKit
import Combine
import PluginAPI
import SwiftUI

struct Shards: View {
  let theme: Theme
  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      func facet(_ points: [CGPoint], _ color: Color) {
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        context.fill(path, with: .color(color))
      }
      let a = CGPoint(x: 6, y: 0)
      let b = CGPoint(x: w - 3, y: 0)
      let c = CGPoint(x: w - 10, y: h * 0.42)
      let d = CGPoint(x: w, y: h * 0.7)
      let e = CGPoint(x: w - 7, y: h)
      let f = CGPoint(x: 1, y: h)
      let g = CGPoint(x: 9, y: h * 0.65)
      let i = CGPoint(x: 0, y: h * 0.4)
      let j = CGPoint(x: 12, y: h * 0.28)
      facet([a, b, c, d, e, f, g, i, j], theme.accent)
      facet([b, c, CGPoint(x: w - 65, y: h)], .white.opacity(0.24))
      facet([d, e, CGPoint(x: w - 56, y: h * 0.4)], theme.facet.opacity(0.22))
      facet([a, j, CGPoint(x: 45, y: h)], .white.opacity(0.3))
      facet([f, g, CGPoint(x: 50, y: h)], theme.facet.opacity(0.18))
    }
  }
}

struct Editor: NSViewRepresentable {
  let editor: NSTextView
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.backgroundColor = editor.backgroundColor
    editor.isVerticallyResizable = true
    editor.isHorizontallyResizable = false
    editor.autoresizingMask = [.width]
    editor.textContainer?.widthTracksTextView = true
    editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
    scroll.documentView = editor
    return scroll
  }
  func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

private struct HoverButton: ButtonStyle {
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
  let toolbar: ProjectToolbar
  let closeWindow: () -> Void
  let cancelSession: () -> Void
  private var pluginContext: PluginContext {
    PluginContext(fontSize: model.fontSize, accent: theme.accent)
  }
  @State private var managingServers = false
  @State private var serverDraft: LanguageServerProvider?
  @State var go = false
  @State var location = ""
  let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        if left && model.sidebar {
          tree
        }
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
            Editor(editor: model.editor)
          } else {
            VStack(spacing: 18) {
              Image(systemName: "folder").font(.system(size: 44, weight: .light)).foregroundStyle(
                theme.accent)
              Text(model.root.lastPathComponent).font(.title2.weight(.semibold))
              HStack(spacing: 12) {
                Button(action: toolbar.find) { Label("Find File", systemImage: "magnifyingglass") }
                  .help("Find File (⌘P)")
                Button(action: model.create) { Label("New File", systemImage: "square.and.pencil") }
                  .help("New File (⌘N)")
              }.controlSize(.large).buttonStyle(.bordered)
            }
          }
        }
        if !left && model.sidebar {
          tree
        }
      }
      if let launch = model.launchSession {
        Divider()
        sessionBar(launch.configuration)
      }
      footer
    }
    .frame(minWidth: 800, minHeight: 500)
    .background(theme.background.ignoresSafeArea())
    .foregroundStyle(theme.text)
    .font(.system(size: 13))
    .buttonStyle(HoverButton())
    .tint(theme.accent)
    .preferredColorScheme(.dark)
    .sheet(isPresented: $managingServers) { ServerManager(model: model) }
    .sheet(item: $serverDraft) { server in
      ServerForm(service: model.languageService, server: server)
    }
    .onChange(of: theme, initial: true) { model.editor.apply(theme) }
    .onReceive(tick) { _ in model.checkDisk() }
    .onChange(of: model.query) {
      if model.query.isEmpty { toolbar.clear() }
    }
    .onChange(of: model.sidebar) { toolbar.updateSidebar() }
    .overlay(alignment: .top) {
      if !model.query.isEmpty { results.padding(.top, 4) }
    }
  }
  var results: some View {
    VStack(alignment: .leading, spacing: 0) {
      if model.hits.isEmpty {
        Text(model.searching ? "Searching…" : "No matches").padding()
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 2) {
              ForEach(model.hits.indices, id: \.self) { idx in
                let hit = model.hits[idx]
                VStack(alignment: .leading, spacing: 0) {
                  if model.content && (idx == 0 || model.hits[idx - 1].item.id != hit.item.id) {
                    Text(hit.item.path).foregroundStyle(theme.accent).padding(.top, 6)
                  }
                  Button {
                    model.select(hit)
                  } label: {
                    HStack {
                      if let snippet = hit.snippet {
                        Text("\(hit.line)").foregroundStyle(theme.muted)
                        Text(snippet).font(Font(Typography.font(13)))
                      } else {
                        Image(systemName: hit.item.folder ? "folder" : "doc")
                        Text(hit.item.name)
                        Spacer()
                        Text((hit.item.path as NSString).deletingLastPathComponent).foregroundStyle(
                          theme.muted)
                      }
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(6)
                      .contentShape(Rectangle())
                  }.background(
                    idx == model.selectedIndex ? theme.result : .clear,
                    in: RoundedRectangle(cornerRadius: 9)
                  )
                  .accessibilityAddTraits(idx == model.selectedIndex ? .isSelected : [])
                  .help(
                    hit.snippet == nil
                      ? hit.item.path : "\(hit.item.path):\(hit.line):\(hit.column)")
                }.id(idx)
              }
            }
          }.frame(
            height: min(
              340,
              CGFloat(model.hits.count) * 32 + CGFloat(
                Set(model.hits.compactMap { $0.snippet == nil ? nil : $0.item.id }).count) * 25)
          )
          .onChange(of: model.selectedIndex) { proxy.scrollTo(model.selectedIndex) }
        }
        Divider().padding(.vertical, 7)
        HStack {
          Text("↑↓  Navigate")
          Spacer()
          Text("↩  Open")
          Spacer()
          Text("esc  Close")
        }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.bottom, 2)
      }
    }.buttonStyle(HoverButton()).font(.system(size: 13)).foregroundStyle(
      theme.text
    )
    .padding(9).frame(width: 460, alignment: .leading)
    .panelGlass(radius: 18)
    .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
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
    }.frame(width: 252).panelGlass(radius: 20).padding(.horizontal, 10).padding(.top, 4)
  }
  private var treeRows: some View {
    LazyVStack(spacing: 1) {
      ForEach(visible) { entry in
        let active = entry.url == model.activeURL
        Button {
          if entry.folder {
            if !model.expanded.insert(entry.url).inserted { model.expanded.remove(entry.url) }
          } else {
            model.open(entry.url)
          }
        } label: {
          HStack(spacing: 7) {
            Image(
              systemName: model.expanded.contains(entry.url)
                ? "chevron.down" : "chevron.right"
            ).font(.caption).frame(width: 10).opacity(entry.folder ? 1 : 0)
            Image(systemName: entry.folder ? "folder.fill" : "doc.text").foregroundStyle(
              active
                ? theme.background : (entry.folder ? theme.accent : theme.text.opacity(0.8)))
            Text(entry.name).fontWeight(active ? .medium : .regular).lineLimit(1)
              .truncationMode(.middle)
          }.padding(.leading, CGFloat(min(entry.depth, 7)) * 13 + 10).frame(
            maxWidth: .infinity, minHeight: 30, alignment: .leading
          )
          .foregroundStyle(active ? theme.background : theme.text).background {
            if active { Shards(theme: theme).clipShape(RoundedRectangle(cornerRadius: 9)) }
          }.contentShape(Rectangle())
        }.help(
          entry.folder
            ? (model.expanded.contains(entry.url) ? "Collapse " : "Expand ") + entry.path
            : entry.path
        ).id(entry.id)
      }
    }.padding(7)
  }
  private func sessionBar(_ configuration: FormatManifest.Session) -> some View {
    HStack(spacing: 10) {
      Text(configuration.title).fontWeight(.semibold).lineLimit(1)
      Spacer()
      if model.atLaunchFile {
        ForEach(configuration.actions, id: \.self) { action in
          switch action {
          case .save:
            Button("Save") { _ = model.finish() }.help("Save (⌘S)")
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
      Image(systemName: model.activeURL == nil ? "folder" : "doc.text").foregroundStyle(.secondary)
      Text(model.path).lineLimit(1).truncationMode(.middle)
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
      Spacer()
      if model.canPreview {
        Picker("View", selection: Binding(get: { model.showingPreview }, set: model.switchView)) {
          Text("Source").tag(false)
          Text("Preview").tag(true)
        }
        .labelsHidden().pickerStyle(.segmented).fixedSize()
        .help(model.showingPreview ? "Show Source (⇧⌘V)" : "Show Preview (⇧⌘V)")
      }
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
      } else if let viewer = model.viewer {
        Label("Read Only", systemImage: "lock")
        Text(viewer.format.manifest.name)
      } else if model.warning != nil {
        Button("Saving paused · Review") { model.resolve() }.foregroundStyle(theme.warning).help(
          "Review Unsaved Changes")
      } else if model.dirty {
        Button("Save") { _ = model.finish() }.foregroundStyle(theme.accent).help("Save (⌘S)")
      }
      if let message = model.navigationMessage {
        Text(message).foregroundStyle(theme.muted).lineLimit(1)
      }
      if model.canSave {
        let errors = model.editor.diagnostics.filter { $0.severity == 1 }.count
        let warnings = model.editor.diagnostics.filter { $0.severity == 2 }.count
        if errors > 0 {
          Label(String(errors), systemImage: "xmark.circle").foregroundStyle(theme.error)
        }
        if warnings > 0 {
          Label(String(warnings), systemImage: "exclamationmark.triangle").foregroundStyle(
            theme.warning)
        }
        if !model.showingPreview {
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
          Circle().fill(model.languageService.ready ? theme.stringLiteral : theme.warning)
            .frame(width: 7, height: 7).help(model.languageService.status)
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
          ServerMenu(model: model, draft: $serverDraft, managing: $managingServers)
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
  @ViewBuilder fileprivate func panelGlass(radius: CGFloat) -> some View {
    let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
    if #available(macOS 26, *) {
      glassEffect(.regular, in: shape)
    } else {
      background(.regularMaterial, in: shape)
    }
  }
}
