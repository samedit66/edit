import AppKit
import LanguageServer

@MainActor
final class CompletionPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate {
  private let panel = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: true)
  private let list = NSScrollView()
  private let table = NSTableView()
  private let help = NSScrollView()
  private let documentation = NSTextView()
  private var theme = Theme.icy
  private var size = 14
  private var rows: [CompletionItem] = []
  private var prefix = ""
  private var selected = 0
  private var caret = NSRect.zero
  var accept: ((Int) -> Void)?

  override init() {
    super.init()
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.hidesOnDeactivate = true
    let content = panel.contentView!
    content.wantsLayer = true
    content.layer?.cornerRadius = 8
    content.layer?.masksToBounds = true
    content.layer?.borderWidth = 1
    let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
    table.addTableColumn(column)
    table.headerView = nil
    table.style = .plain
    table.intercellSpacing = .zero
    table.selectionHighlightStyle = .none
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.action = #selector(click)
    list.documentView = table
    documentation.isEditable = false
    documentation.isSelectable = false
    documentation.textContainerInset = NSSize(width: 8, height: 8)
    documentation.isVerticallyResizable = true
    documentation.autoresizingMask = .width
    help.documentView = documentation
    for view in [list, help] {
      view.hasVerticalScroller = true
      view.scrollerStyle = .overlay
      view.autohidesScrollers = true
      content.addSubview(view)
    }
  }

  @objc private func click() {
    if rows.indices.contains(table.clickedRow) { accept?(table.clickedRow) }
  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func pending() {
    table.isEnabled = false
    panel.alphaValue = 0.78
  }

  func pageHelp(up: Bool) -> Bool {
    guard !help.isHidden, panel.parent != nil else { return false }
    if up { documentation.pageUp(nil) } else { documentation.pageDown(nil) }
    return true
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let item = rows[row]
    let id = NSUserInterfaceItemIdentifier("completion")
    let cell =
      table.makeView(withIdentifier: id, owner: self) as? CompletionCell ?? CompletionCell()
    cell.identifier = id
    cell.layer?.backgroundColor =
      NSColor(row == selected ? theme.selection : theme.background).cgColor
    cell.symbol.image = NSImage(
      systemSymbolName: SymbolIcon(completion: item.kind).rawValue, accessibilityDescription: nil)
    cell.symbol.contentTintColor = NSColor(theme.accent)
    let name = NSMutableAttributedString(
      string: item.label,
      attributes: [.font: Typography.font(size), .foregroundColor: NSColor(theme.text)])
    for match in NameMatch(item.label, prefix)?.ranges ?? [] {
      name.addAttribute(.foregroundColor, value: NSColor(theme.accent), range: match)
    }
    if item.deprecated == true || item.tags?.contains(1) == true {
      name.addAttribute(
        .strikethroughStyle, value: 1, range: NSRange(location: 0, length: name.length))
    }
    cell.name.attributedStringValue = name
    cell.info.font = .systemFont(ofSize: CGFloat(size - 2))
    cell.info.textColor = NSColor(theme.muted)
    cell.info.stringValue =
      item.labelDetails?.description ?? item.labelDetails?.detail ?? item.detail ?? ""
    cell.needsLayout = true
    return cell
  }

  func hide() {
    guard panel.parent != nil else { return }
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    rows = []
    table.reloadData()
  }

  func show(_ items: [CompletionItem], prefix: String, selected: Int, editor: TextEditor) {
    guard let window = editor.window else { return }
    let offset = editor.selectedRange().location
    caret = editor.firstRect(
      forCharacterRange: NSRange(location: offset, length: 0), actualRange: nil)
    theme = editor.diagnosticTheme
    size = min(22, max(12, Int(editor.font?.pointSize ?? 16) - 1))
    table.isEnabled = true
    panel.alphaValue = 1
    rows = items
    self.prefix = prefix
    self.selected = selected
    table.rowHeight = CGFloat(size + 10)
    table.backgroundColor = NSColor(theme.background)
    documentation.backgroundColor = NSColor(theme.background)
    panel.contentView?.layer?.backgroundColor = NSColor(theme.background).cgColor
    panel.contentView?.layer?.borderColor = NSColor(theme.muted).withAlphaComponent(0.55).cgColor
    if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
    table.reloadData()
    display(nil)
    if !rows.isEmpty { table.scrollRowToVisible(selected) }
  }

  func select(_ row: Int) {
    let dirty = IndexSet([row, selected])
    selected = row
    table.reloadData(forRowIndexes: dirty, columnIndexes: IndexSet(integer: 0))
    table.scrollRowToVisible(row)
  }

  func display(_ text: NSAttributedString?) {
    guard let parent = panel.parent,
      let display = NSScreen.screens.first(where: { $0.frame.contains(caret.origin) })
        ?? parent.screen
    else { return }
    let screen = display.visibleFrame.insetBy(dx: 6, dy: 6)
    let hasText = (text?.length ?? 0) > 0
    guard !rows.isEmpty || hasText else { return }
    let width: CGFloat = rows.isEmpty ? 0 : min(screen.width, CGFloat(size) * 26)
    let docWidth: CGFloat = hasText ? min(screen.width, rows.isEmpty ? 520 : 370) : 0
    let x = max(screen.minX, min(caret.minX - 24, screen.maxX - width))
    let left = x + width + docWidth > screen.maxX && x - docWidth >= screen.minX
    let stacked = !rows.isEmpty && !left && x + width + docWidth > screen.maxX
    let below = caret.minY - screen.minY - 4
    let above = screen.maxY - caret.maxY - 4
    let available = max(60, max(below, above))
    let listH = min(available, CGFloat(min(10, rows.count)) * table.rowHeight)
    let bounds = text?.boundingRect(
      with: NSSize(width: docWidth - 26, height: 10000),
      options: [.usesLineFragmentOrigin, .usesFontLeading])
    let docH: CGFloat =
      hasText
      ? min(300, max(0, available - (stacked ? listH : 0)), ceil(bounds?.height ?? 0) + 22) : 0
    let height = stacked ? listH + docH : max(listH, docH)
    let total = stacked ? max(width, docWidth) : width + docWidth
    let origin = max(screen.minX, min(screen.maxX - total, left ? x - docWidth : x))
    let y = below >= height || below >= above ? caret.minY - 4 - height : caret.maxY + 4
    panel.setFrame(
      NSRect(
        x: origin, y: max(screen.minY, min(y, screen.maxY - height)), width: total, height: height),
      display: false)
    list.isHidden = rows.isEmpty
    list.frame = NSRect(
      x: left ? docWidth : 0, y: stacked ? docH : 0, width: width, height: stacked ? listH : height)
    table.tableColumns[0].width = width
    table.sizeLastColumnToFit()
    help.isHidden = !hasText
    if let text, hasText {
      help.frame = NSRect(
        x: left || stacked ? 0 : width, y: 0, width: docWidth, height: stacked ? docH : height)
      documentation.frame = help.contentView.bounds
      documentation.textStorage?.setAttributedString(text)
      documentation.sizeToFit()
      documentation.scrollToBeginningOfDocument(nil)
    }
    panel.orderFront(nil)
  }
}

private final class CompletionCell: NSView {
  let name = NSTextField(labelWithString: "")
  let info = NSTextField(labelWithString: "")
  let symbol = NSImageView()
  init() {
    super.init(frame: .zero)
    wantsLayer = true
    for label in [name, info] {
      label.lineBreakMode = .byTruncatingTail
      label.maximumNumberOfLines = 1
      addSubview(label)
    }
    addSubview(symbol)
  }
  required init?(coder: NSCoder) { nil }
  override func layout() {
    super.layout()
    symbol.frame = NSRect(x: 7, y: bounds.midY - 7, width: 14, height: 14)
    let width = max(0, bounds.width - 38)
    let suffix = min(
      width * 0.42, info.intrinsicContentSize.width,
      max(0, width - name.intrinsicContentSize.width - 8))
    name.frame = NSRect(
      x: 27, y: floor(bounds.midY - name.intrinsicContentSize.height / 2), width: width - suffix,
      height: name.intrinsicContentSize.height)
    info.frame = NSRect(
      x: bounds.maxX - 9 - suffix, y: floor(bounds.midY - info.intrinsicContentSize.height / 2),
      width: suffix, height: info.intrinsicContentSize.height)
  }
}
