import AppKit

@MainActor
final class ProjectToolbar: NSObject, NSMenuItemValidation, NSToolbarDelegate {
  private let model: Workspace
  private let open = NSToolbarItem.Identifier("open")
  private let create = NSToolbarItem.Identifier("create")
  private let search = NSToolbarItem.Identifier("search")
  private let sidebar = NSToolbarItem.Identifier("sidebar")
  private let more = NSToolbarItem.Identifier("more")
  private let toolbar = NSToolbar(identifier: "project")
  private let searchField = NSSearchField()
  private let caseButton = NSPopUpButton(frame: .zero, pullsDown: true)
  private let modeLabel = NSTextField(labelWithString: "")
  private let scope = NSSegmentedControl()
  private let sidebarItem = NSToolbarItem(itemIdentifier: NSToolbarItem.Identifier("sidebar"))

  init(model: Workspace) {
    self.model = model
    super.init()
    model.search.syncField = { [weak self] focus in self?.sync(focus: focus) }
    toolbar.delegate = self
    toolbar.displayMode = .iconOnly
    toolbar.centeredItemIdentifiers = [search]
    searchField.placeholderString = "Search project"
    searchField.toolTip = "Find File (⌘P)"
    searchField.delegate = self
    searchField.controlSize = .large
    searchField.sendsSearchStringImmediately = true
    searchField.target = self
    searchField.action = #selector(submit)
    modeLabel.isHidden = true
    modeLabel.textColor = .secondaryLabelColor
    scope.segmentCount = 2
    scope.setLabel("Files", forSegment: 0)
    scope.setLabel("Text", forSegment: 1)
    scope.setToolTip("Find File (⌘P)", forSegment: 0)
    scope.setToolTip("Find Text in Project", forSegment: 1)
    scope.selectedSegment = 0
    scope.target = self
    scope.action = #selector(changeScope)
    scope.segmentStyle = .rounded
    scope.trackingMode = .selectOne
    caseButton.addItem(withTitle: "Aa")
    caseButton.setAccessibilityLabel("Search case")
    caseButton.refusesFirstResponder = true
    caseButton.menu?.autoenablesItems = false
    for mode in SearchCase.allCases {
      let title =
        switch mode {
        case .smart: "Smart Case"
        case .match: "Match Case"
        case .ignore: "Ignore Case"
        }
      caseButton.addItem(withTitle: title)
      caseButton.lastItem?.representedObject = mode
    }
    caseButton.target = self
    caseButton.action = #selector(changeCase)
    updateCaseButton()
    updateSidebar()
  }

  private func updateCaseButton() {
    for item in caseButton.itemArray {
      guard let mode = item.representedObject as? SearchCase else { continue }
      item.state = mode == model.search.searchCase ? .on : .off
      if item.state == .on { caseButton.toolTip = item.title }
    }
  }

  @objc private func changeCase() {
    guard let mode = caseButton.selectedItem?.representedObject as? SearchCase else { return }
    model.search.searchCase = mode
    updateCaseButton()
    searchField.window?.makeFirstResponder(searchField)
  }

  func install(on window: NSWindow) {
    window.toolbarStyle = .unified
    window.titlebarSeparatorStyle = .none
    window.toolbar = toolbar
  }

  private var left: Bool {
    Preferences.shared.bool(forKey: "sidebarLeft")
  }

  func updateSidebar() {
    let action = model.sidebar ? "Hide Sidebar" : "Show Sidebar"
    sidebarItem.toolTip = action + " (⌘B)"
    sidebarItem.image = NSImage(
      systemSymbolName: left ? "sidebar.left" : "sidebar.right",
      accessibilityDescription: action)
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    [open, create, .flexibleSpace, search, .flexibleSpace, sidebar, more]
  }
  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }

  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    if id == search {
      let item = NSToolbarItem(itemIdentifier: id)
      let stack = NSStackView(views: [searchField, caseButton, scope, modeLabel])
      stack.spacing = 8
      let width = stack.widthAnchor.constraint(equalToConstant: 460)
      width.priority = .defaultHigh
      width.isActive = true
      searchField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      item.view = stack
      item.label = "Search project"
      if #available(macOS 26, *) { item.isBordered = true }
      return item
    }
    if id == more {
      let item = NSMenuToolbarItem(itemIdentifier: id)
      item.label = "More"
      item.toolTip = "More Actions"
      item.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: item.label)
      item.showsIndicator = false
      // The first item supplies the title of the pull-down button.
      item.menu.addItem(withTitle: "More", action: nil, keyEquivalent: "")
      item.menu.addItem(withTitle: "Save", action: #selector(save), keyEquivalent: "").target = self
      item.menu.addItem(withTitle: "Refresh Files", action: #selector(refresh), keyEquivalent: "")
        .target = self
      item.menu.addItem(
        withTitle: "Move Sidebar to Other Side", action: #selector(moveSidebar), keyEquivalent: ""
      ).target = self
      return item
    }
    let item = id == sidebar ? sidebarItem : NSToolbarItem(itemIdentifier: id)
    item.target = self
    switch id {
    case open:
      item.label = "Open"
      item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: item.label)
      item.action = #selector(openProject)
      item.toolTip = "Open Folder or File (⌘O)"
    case create:
      item.label = "New File"
      item.image = NSImage(
        systemSymbolName: "square.and.pencil", accessibilityDescription: item.label)
      item.action = #selector(newFile)
      item.toolTip = "New File (⌘N)"
    case sidebar:
      item.label = "Sidebar"
      item.action = #selector(toggle)
    default: return nil
    }
    return item
  }

  func find() {
    scope.selectedSegment = 0
    changeScope()
    searchField.selectText(nil)
  }
  private func sync(focus: Bool) {
    let search = model.search
    scope.isHidden = !search.mode.local
    caseButton.isHidden = !search.mode.local
    modeLabel.isHidden = search.mode.local
    modeLabel.stringValue =
      search.mode == .workspaceSymbols
      ? "\(model.languageService.language ?? "Project") symbols" : "File Symbols"
    if search.mode == .references { modeLabel.stringValue = "References" }
    searchField.placeholderString =
      search.mode == .references ? "Filter references" : "Search project"
    if searchField.stringValue != search.query { searchField.stringValue = search.query }
    scope.selectedSegment = model.search.mode == .text ? 1 : 0
    if focus {
      searchField.window?.makeFirstResponder(searchField)
      searchField.currentEditor()?.selectedRange = NSRange(
        location: search.query.utf16.count, length: 0)
    }
  }
  @objc private func changeScope() {
    model.search.setScope(scope.selectedSegment == 1 ? .text : .files)
    searchField.toolTip = scope.toolTip(forSegment: scope.selectedSegment)
    searchField.window?.makeFirstResponder(searchField)
  }
  @objc private func submit() {
    if searchField.stringValue.isEmpty, model.search.mode.local { model.search.clear() }
  }
  @objc private func openProject() { model.chooseProject() }
  @objc private func newFile() { model.create() }
  @objc private func toggle() { model.sidebar.toggle() }
  func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
    menuItem.action != #selector(save) || model.canSave
  }
  @objc private func save() { model.saveExplicitly() }
  @objc private func refresh() { model.refresh() }
  @objc private func moveSidebar() {
    Preferences.shared.set(!left, forKey: "sidebarLeft")
    model.sidebar = true
    updateSidebar()
  }
}

extension ProjectToolbar: NSSearchFieldDelegate {
  func controlTextDidChange(_ obj: Notification) { model.search.update(searchField.stringValue) }
  func controlTextDidEndEditing(_ obj: Notification) { model.search.clear() }
  func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    if command == #selector(NSResponder.moveDown(_:))
      || command == #selector(NSResponder.moveUp(_:))
    {
      model.search.navigate(by: command == #selector(NSResponder.moveDown(_:)) ? 1 : -1)
      return true
    }
    if command == #selector(NSResponder.insertNewline(_:)) {
      model.search.openSelected()
      return true
    }
    if command == #selector(NSResponder.cancelOperation(_:)) {
      model.search.clear()
      searchField.window?.makeFirstResponder(
        model.document == nil || model.unsupported != nil || model.showingPreview
          ? nil : model.editor)
      return true
    }
    return false
  }
}
