import AppKit
import SwiftUI

@MainActor
final class Delegate: NSObject, NSMenuItemValidation, NSApplicationDelegate, NSWindowDelegate {
  let model: Workspace
  let target: Target?

  init(target: Target? = nil, registry: ExtensionRegistry = .installed(), wait: Bool = false) {
    self.target = target
    model = Workspace(
      root: FileManager.default.homeDirectoryForCurrentUser, registry: registry,
      hasProject: target != nil)
    super.init()
    if wait {
      model.waitedFile = target?.file
      model.cancelWait = { [weak self] in self?.cancelWait() }
      model.closeWaitedWindow = { [weak self] in self?.window.performClose(nil) }
    }
  }
  lazy var projectToolbar = ProjectToolbar(model: model)
  let window = ProjectWindow(
    contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720),
    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
    backing: .buffered, defer: false)
  func application(_ application: NSApplication, open urls: [URL]) {
    for url in urls where url.isFileURL {
      do {
        if try openInWelcomeWindow(url) { continue }
        // Each project runs in its own process, including Git and --wait sessions.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.open(
          [url], withApplicationAt: Bundle.main.bundleURL, configuration: configuration
        ) { _, error in
          if let error { Task { @MainActor in NSAlert(error: error).runModal() } }
        }
      } catch {
        model.show(error)
      }
    }
  }

  func openInWelcomeWindow(_ url: URL) throws -> Bool {
    guard !model.hasProject, model.activeURL == nil else { return false }
    try model.start(Target(url.path, useGitRoot: false))
    return true
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let bar = NSMenu()
    func menu(_ title: String) -> NSMenu {
      let m = NSMenu(title: title)
      bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = m
      return m
    }
    let app = menu("edit")
    app.addItem(withTitle: "Settings…", action: #selector(settings), keyEquivalent: ",").target =
      self
    app.addItem(.separator())
    app.addItem(
      withTitle: "Quit edit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    let file = menu("File")
    for (name, key, action) in [
      ("New File", "n", #selector(newFile)), ("New Folder…", "N", #selector(newFolder)),
      ("Open…", "o", #selector(openProject)),
      ("Save", "s", #selector(save)), ("Close", "w", #selector(close)),
    ] {
      file.addItem(withTitle: name, action: action, keyEquivalent: key).target = self
    }
    let edit = menu("Edit")
    edit.addItem(
      withTitle: "Format Selection", action: #selector(TextEditor.formatSelection),
      keyEquivalent: "f"
    ).keyEquivalentModifierMask = [.control, .option]
    edit.addItem(
      withTitle: "Format Document", action: #selector(TextEditor.formatDocument), keyEquivalent: "f"
    ).keyEquivalentModifierMask = [.option, .shift]
    for (name, key, action) in [
      ("Undo", "z", "undo:"), ("Redo", "Z", "redo:"), ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
      ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:"),
    ] {
      edit.addItem(withTitle: name, action: Selector(action), keyEquivalent: key)
    }
    edit.addItem(
      withTitle: "Find in File…", action: #selector(NSTextView.performFindPanelAction(_:)),
      keyEquivalent: "f"
    ).tag = NSTextFinder.Action.showFindInterface.rawValue
    edit.addItem(withTitle: "Find File…", action: #selector(find), keyEquivalent: "p").target = self
    edit.addItem(
      withTitle: "Show Completions", action: #selector(TextEditor.showCompletions),
      keyEquivalent: " "
    ).keyEquivalentModifierMask = .control
    edit.addItem(
      withTitle: "Show Signature Help", action: #selector(TextEditor.showSignature),
      keyEquivalent: " "
    ).keyEquivalentModifierMask = [.control, .shift]
    edit.addItem(
      withTitle: "Rename Symbol…", action: #selector(TextEditor.renameSymbol),
      keyEquivalent: String(UnicodeScalar(NSF2FunctionKey)!)
    ).keyEquivalentModifierMask = []
    edit.addItem(
      withTitle: "Undo Project Edit", action: #selector(Workspace.undoProjectEdit),
      keyEquivalent: ""
    ).target = model
    edit.addItem(
      withTitle: "Redo Project Edit", action: #selector(Workspace.redoProjectEdit),
      keyEquivalent: ""
    ).target = model
    edit.addItem(
      withTitle: "Code Actions…", action: #selector(TextEditor.showCodeActions), keyEquivalent: ".")
    edit.addItem(
      withTitle: "Organize Imports", action: #selector(TextEditor.organizeImports),
      keyEquivalent: "o"
    ).keyEquivalentModifierMask = [.option, .shift]
    model.addNavigationCommands(to: menu("Navigate"))
    let view = menu("View")
    view.addItem(withTitle: "Toggle Sidebar", action: #selector(toggle), keyEquivalent: "b")
      .target = self
    model.addPreviewCommand(to: view)
    view.addItem(.separator())
    model.addFontCommands(to: view)
    NSApp.mainMenu = bar
    window.tabbingMode = .disallowed
    window.workspace = model
    window.delegate = self
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    projectToolbar.install(on: window)
    window.isReleasedWhenClosed = false
    window.appearance = NSAppearance(named: .darkAqua)
    window.contentView = NSHostingView(
      rootView: EditWindow(
        model: model, toolbar: projectToolbar,
        closeWindow: { [weak self] in self?.close() },
        cancelSession: { [weak self] in self?.cancelSession() }))
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    if !model.registry.diagnostics.isEmpty {
      let alert = NSAlert()
      alert.messageText = "Some plugins could not be loaded"
      alert.informativeText = model.registry.diagnostics.joined(separator: "\n")
      alert.runModal()
    }
    do {
      if let target {
        if try model.launch(target),
          let configuration = model.launchSession?.configuration,
          configuration.actions.contains(.cancel)
        {
          file.addItem(.separator())
          file.addItem(
            withTitle: "Cancel \(configuration.title)", action: #selector(cancelSession),
            keyEquivalent: "."
          ).target = self
        } else if model.cancelWait != nil {
          file.addItem(.separator())
          file.addItem(
            withTitle: "Cancel Wait", action: #selector(cancelWait), keyEquivalent: "."
          ).target = self
        }
      }
    } catch {
      fail(error)
    }
  }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    if menuItem.action == #selector(settings) || menuItem.action == #selector(close) { return true }
    if !model.hasProject, let action = menuItem.action,
      [#selector(newFolder), #selector(toggle), #selector(find)].contains(action)
    {
      return false
    }
    return window.isKeyWindow && (menuItem.action != #selector(save) || model.canSave)
  }
  @objc func cancelWait() {
    if model.finish() { exitAfterShutdown(EXIT_FAILURE) }
  }
  @objc func cancelSession() {
    // Normal AppKit termination would save the draft and report success to the caller.
    if let status = model.cancelSession() { exitAfterShutdown(status) }
  }
  private func exitAfterShutdown(_ status: Int32) {
    guard model.languageService.needsShutdown else { exit(status) }
    Task {
      await model.languageService.shutdown()
      exit(status)
    }
  }
  @objc func save() { model.saveExplicitly() }
  @objc func find() {
    projectToolbar.find()
  }
  @objc func toggle() { model.sidebar.toggle() }
  @objc func newFolder() { model.createFolder(in: model.creationFolder) }
  @objc func newFile() { model.create() }
  @objc func openProject() { model.chooseProject() }
  @objc func settings() { projectToolbar.settings.show() }
  @objc func close() { NSApp.keyWindow?.performClose(nil) }
  func windowWillClose(_ notification: Notification) {
    projectToolbar.settings.close()
  }
  private var closingWindow = false
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    closingWindow = model.finishLaunch()
    return closingWindow
  }
  func windowDidResignKey(_ notification: Notification) {
    model.recentSelection = nil
    model.editor.completions.dismiss()
    model.save()
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    // AppKit also asks to terminate after the last window has already closed.
    guard closingWindow || model.finishLaunch() else { return .terminateCancel }
    guard model.languageService.needsShutdown else { return .terminateNow }
    Task {
      await model.languageService.shutdown()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }
}

func fail(_ error: Error) -> Never {
  FileHandle.standardError.write(Data("edit: \(error.localizedDescription)\n".utf8))
  exit(EXIT_FAILURE)
}

do {
  let arguments = Array(CommandLine.arguments.dropFirst())
  let cli = try CLI(arguments)
  if let output = cli.output {
    print(output)
    exit(EXIT_SUCCESS)
  }
  let registry = ExtensionRegistry.installed()
  let finder = arguments.isEmpty && Bundle.main.bundleIdentifier == "local.edit.texteditor"
  let target = finder ? nil : try cli.target()
  let wait = target.map { cli.shouldWait(for: $0, registry: registry) } ?? false
  if let target, !wait && !cli.foreground {
    try cli.detach(target)
    exit(EXIT_SUCCESS)
  }
  // The detached command inherits the terminal environment even after closing its TTY.
  if !finder {
    EnvironmentProcess.shell.task = Task { ProcessInfo.processInfo.environment }
  }
  let application = NSApplication.shared
  let delegate = Delegate(target: target, registry: registry, wait: wait)
  application.setActivationPolicy(.regular)
  if Bundle.main.bundleIdentifier != "local.edit.texteditor",
    let url = Bundle.module.url(forResource: "caret", withExtension: "icns"),
    let icon = NSImage(contentsOf: url)
  {
    application.applicationIconImage = icon
  }
  application.delegate = delegate
  withExtendedLifetime(delegate) { application.run() }
} catch {
  fail(error)
}
