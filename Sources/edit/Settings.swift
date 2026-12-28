import SwiftUI

enum SettingsSection: String, CaseIterable {
  case tools = "Tools & Trust"
  case appearance = "Appearance"
  case servers = "Language Servers"
  case formatting = "Formatting"
  case diagnostics = "Diagnostics"
  case hints = "Inlay Hints"

  var icon: String {
    switch self {
    case .tools: "lock"
    case .appearance: "circle.lefthalf.filled"
    case .servers: "server.rack"
    case .formatting: "slider.horizontal.3"
    case .diagnostics: "exclamationmark.triangle"
    case .hints: "curlybraces"
    }
  }

  func matches(_ text: String) -> Bool {
    let keywords =
      switch self {
      case .tools:
        ToolTab.allCases.map(\.searchTerms).joined(separator: " ")
      case .appearance:
        "theme font size sidebar location left right icy violet monochromator markdown remote images badges"
          + " text editor wrap lines show whitespace spaces tabs selection never always"
          + " auto save autosave delay focus change seconds"
      case .servers:
        "language server add restart semantic highlighting executable arguments suggestions completion signature help trigger manually"
      case .formatting:
        "add formatter default format on save tab size insert spaces ruff black blue"
      case .diagnostics: "show on hover delay quick fix check project in background"
      case .hints: "show inlay hints type parameter"
      }
    let index = rawValue + " " + keywords
    return text.split(whereSeparator: \.isWhitespace).allSatisfy {
      index.localizedCaseInsensitiveContains(String($0))
    }
  }
}

@MainActor
final class SettingsWindow: NSObject, ObservableObject, NSWindowDelegate {
  @Published var section = SettingsSection.appearance
  @Published var toolTab = ToolTab.project
  @Published var formatID = ""
  @Published var query = ""
  private let model: Workspace
  private var window: NSWindow?

  init(model: Workspace) { self.model = model }

  func show(_ destination: SettingsSection? = nil, toolTab: ToolTab = .project) {
    if let window, window.attachedSheet != nil {
      window.makeKeyAndOrderFront(nil)
      return
    }
    if destination != nil || window?.isVisible != true {
      query = ""
      formatID = model.language?.manifest.id ?? model.registry.languages.first?.manifest.id ?? ""
    }
    if destination == .tools { self.toolTab = toolTab }
    if let destination { section = destination }
    if window == nil {
      let panel = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 820, height: 565),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
        defer: false)
      panel.title = "Settings"
      panel.delegate = self
      panel.tabbingMode = .disallowed
      panel.isReleasedWhenClosed = false
      panel.appearance = NSAppearance(named: .darkAqua)
      panel.contentView = NSHostingView(rootView: SettingsView(model: model, state: self))
      panel.center()
      window = panel
    }
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.makeKeyAndOrderFront(nil)
  }

  func close() { window?.close() }

  func windowWillClose(_ notification: Notification) {
    window = nil
  }
}

private struct SettingsView: View {
  @ObservedObject var model: Workspace
  @ObservedObject var state: SettingsWindow
  @AppStorage("theme", store: Preferences.shared) private var theme: Theme = .icy
  @AppStorage("sidebarLeft", store: Preferences.shared) private var left = false
  @AppStorage("markdownRemoteImages", store: Preferences.shared) private var remoteImages = false
  @AppStorage("wrapLines", store: Preferences.shared) private var wrapLines = true
  @AppStorage("showWhitespace", store: Preferences.shared) private var whitespace: WhitespaceMode =
    .selection
  @AppStorage("showHover", store: Preferences.shared) private var hover = true
  @AppStorage("hoverDelay", store: Preferences.shared) private var delay = 400
  @AppStorage("showQuickFix", store: Preferences.shared) private var quickFix = true

  var body: some View {
    let sections = SettingsSection.allCases.filter { $0.matches(state.query) }
    HStack(spacing: 0) {
      VStack {
        TextField("Search settings", text: $state.query).textFieldStyle(.roundedBorder).padding(10)
        List(sections, id: \.self, selection: $state.section) { item in
          Label(item.rawValue, systemImage: item.icon).padding(.vertical, 4)
        }.listStyle(.sidebar).scrollContentBackground(.hidden)
      }.frame(width: 205).background(.thinMaterial)
      Divider()
      if sections.isEmpty {
        ContentUnavailableView.search(text: state.query)
      } else {
        VStack(spacing: 0) {
          HStack {
            Text(state.section.rawValue).font(.title.bold())
            Spacer()
            if state.section == .tools, model.trust.identity != nil {
              let trusted = model.trust.permit != nil
              Button {
                state.toolTab = .trust
              } label: {
                Label(
                  trusted ? "Trusted" : "Restricted",
                  systemImage: trusted ? "checkmark.shield" : "lock.shield")
              }.buttonStyle(.plain).foregroundStyle(trusted ? theme.atom : theme.warning)
                .help("Manage project trust")
            }
            if [.servers, .formatting, .hints].contains(state.section) {
              Picker("Language", selection: $state.formatID) {
                ForEach(model.registry.languages, id: \.manifest.id) { format in
                  Text(format.manifest.name).tag(format.manifest.id)
                }
              }.labelsHidden().frame(width: 165)
            }
          }.padding(.horizontal, 22).padding(.top, 22)
          if state.section == .tools {
            Picker("Tools & Trust", selection: $state.toolTab) {
              ForEach(ToolTab.allCases, id: \.self) { tab in Text(tab.rawValue).tag(tab) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 22).padding(.top, 14)
          }
          Form { controls }.formStyle(.grouped).scrollContentBackground(.hidden).toggleStyle(
            .switch)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }.frame(minWidth: 740, minHeight: 450)
      .background(theme.background).tint(theme.accent).preferredColorScheme(.dark)
      .onChange(of: state.query) {
        if let tab = ToolTab.matching(state.query) { state.toolTab = tab }
      }
      .onChange(of: sections) {
        if let first = sections.first, !sections.contains(state.section) { state.section = first }
      }
  }

  @ViewBuilder private var controls: some View {
    let service = model.languageService
    switch state.section {
    case .tools: ToolPreferences(model: model, tab: state.toolTab)
    case .appearance:
      Picker("Theme", selection: $theme) {
        ForEach(Theme.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }
      Stepper(
        "Font Size · \(model.fontSize) pt",
        value: Binding(get: { model.fontSize }, set: { model.resizeFont(to: $0) }),
        in: Typography.range)
      Section("Text Editor") {
        Picker("Auto Save", selection: $model.autoSave) {
          ForEach(AutoSave.allCases, id: \.self) { Text($0.title).tag($0) }
        }.help("Changes also save when the window loses focus or you switch or close files.")
        Toggle("Wrap Lines", isOn: $wrapLines)
          .help("Fit long lines to the editor width without changing the file.")
        Picker("Show Whitespace", selection: $whitespace) {
          ForEach(WhitespaceMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.help("Show spaces as dots and tabs as arrows.")
      }
      Section("Sidebar") {
        Toggle("Show Sidebar", isOn: $model.sidebar)
        Picker("Sidebar Location", selection: $left) {
          Text("Left").tag(true)
          Text("Right").tag(false)
        }
      }
      Section("Markdown") {
        Toggle("Load Remote Images in Markdown Preview", isOn: $remoteImages)
          .help("Allow HTTPS requests to image hosts, including badges, in all Markdown files.")
      }
    case .diagnostics:
      Section {
        Toggle(
          "Check Project in Background",
          isOn: Binding(
            get: { service.backgroundChecks }, set: { service.backgroundChecks = $0 }))
      } footer: {
        Text(
          "Request project diagnostics from supported servers. You can always refresh them in Problems."
        )
      }
      Toggle("Show on Hover", isOn: $hover)
        .onChange(of: hover) { model.editor.hideDiagnostic() }
      Stepper("Hover Delay · \(delay) ms", value: $delay, in: 100...1500, step: 100).disabled(
        !hover)
      Toggle("Show Quick Fix", isOn: $quickFix).disabled(!hover)
        .onChange(of: quickFix) { model.editor.hideDiagnostic() }
    case .servers, .formatting, .hints:
      if let manifest = model.registry.languages.first(where: { $0.manifest.id == state.formatID })?
        .manifest
      {
        let language = manifest.languageServer?.languageId ?? manifest.id
        if state.section == .formatting {
          FormattingSettings(
            model: model,
            registry: FormatterRegistry(
              preferences: service.registry.preferences, language: language))
        } else if state.section == .servers {
          Section("All Languages") {
            Picker(
              "Show Suggestions",
              selection: Binding(
                get: { service.suggestions }, set: { service.suggestions = $0 })
            ) {
              ForEach(LanguageService.Suggestions.allCases, id: \.self) { mode in
                Text(mode.rawValue).tag(mode)
              }
            }
            Toggle(
              "Show Signature Help Automatically",
              isOn: Binding(
                get: { service.automaticSignatures }, set: { service.automaticSignatures = $0 }))
          }
          ServerSettings(
            model: model, language: language, fallback: manifest.languageServer?.default)
          Toggle(
            "Semantic Highlighting",
            isOn: Binding(
              get: { service.semanticEnabled(for: language) },
              set: { service.setSemantic($0, for: language) }))
          if language == service.language && service.ready
            && service.capabilities.semanticTokens == nil
          {
            Text("No semantic tokens from the current server.").foregroundStyle(.secondary)
          }
        } else {
          ForEach(HintSetting.allCases, id: \.self) { setting in
            Toggle(
              setting.rawValue,
              isOn: Binding(
                get: { service.enabled(setting, for: language) },
                set: { service.setHint(setting, enabled: $0, for: language) })
            )
            .disabled(setting != .enabled && !service.enabled(.enabled, for: language))
          }
          if language == service.language && service.ready && !service.capabilities.inlayHints {
            Text("No inlay hints from the current server.").foregroundStyle(.secondary)
          }
        }
      }
    }
  }
}
