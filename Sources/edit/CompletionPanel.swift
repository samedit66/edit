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
  private let documentation = CompletionDocumentation()
  private var theme = Theme.icy
  private var size = 14
  private var rows: [CompletionItem] = []
  private var prefix = ""
  private var selected = 0
  private weak var editor: TextEditor?
  private var lastText: NSAttributedString?
  private var viewportSize = NSSize.zero
  private let divider = NSBox()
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
    help.documentView = documentation
    for view in [list, help] {
      view.hasVerticalScroller = true
      view.scrollerStyle = .overlay
      view.autohidesScrollers = true
      content.addSubview(view)
    }
    divider.boxType = .custom
    divider.borderWidth = 0
    content.addSubview(divider)
  }

  @objc private func click() {
    if rows.indices.contains(table.clickedRow) { accept?(table.clickedRow) }
  }
  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func reposition() {
    guard panel.parent != nil else { return }
    let offset = help.contentView.bounds.origin
    display(lastText)
    help.contentView.scroll(to: offset)
    help.reflectScrolledClipView(help.contentView)
  }

  func pageHelp(up: Bool) -> Bool {
    guard !help.isHidden, panel.isVisible else { return false }
    help.pageDocumentation(up: up)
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
    cell.info.textColor = NSColor(row == selected ? theme.text : theme.muted)
    cell.info.stringValue = item.compactDetail
    cell.toolTip = [
      item.label, item.detail ?? item.labelDetails?.detail ?? item.labelDetails?.description,
    ].compactMap { $0 }
      .joined(separator: "\n")
    cell.needsLayout = true
    return cell
  }

  func hide() {
    guard panel.parent != nil else { return }
    panel.parent?.removeChildWindow(panel)
    panel.orderOut(nil)
    rows = []
    lastText = nil
    table.reloadData()
  }

  func show(_ items: [CompletionItem], prefix: String, selected: Int, editor: TextEditor) {
    guard let window = editor.window else { return }
    self.editor = editor
    theme = editor.diagnosticTheme
    size = min(22, max(12, Int(editor.font?.pointSize ?? 16) - 1))
    rows = items
    self.prefix = prefix
    self.selected = selected
    table.rowHeight = CGFloat(size + 10)
    table.backgroundColor = NSColor(theme.background)
    divider.fillColor = NSColor(theme.muted).withAlphaComponent(0.45)
    documentation.backgroundColor = NSColor(theme.background)
    panel.contentView?.layer?.backgroundColor = NSColor(theme.background).cgColor
    panel.contentView?.layer?.borderColor = NSColor(theme.muted).withAlphaComponent(0.55).cgColor
    if panel.parent !== window { window.addChildWindow(panel, ordered: .above) }
    table.reloadData()
  }

  func select(_ row: Int) {
    let dirty = IndexSet([row, selected])
    selected = row
    table.reloadData(forRowIndexes: dirty, columnIndexes: IndexSet(integer: 0))
    table.scrollRowToVisible(row)
  }

  func fitViewport() {
    guard let editor, panel.parent != nil, editor.visibleRect.size != viewportSize else { return }
    reposition()
  }

  func display(_ text: NSAttributedString?) {
    guard let parent = panel.parent, let editor, let display = parent.screen else { return }
    viewportSize = editor.visibleRect.size
    lastText = text
    let viewport = parent.convertToScreen(editor.convert(editor.visibleRect, to: nil))
      .intersection(display.visibleFrame).insetBy(dx: 6, dy: 6)
    let caret = editor.firstRect(
      forCharacterRange: NSRange(location: editor.selectedRange().location, length: 0),
      actualRange: nil)
    let hasText = (text?.length ?? 0) > 0
    guard !rows.isEmpty || hasText else { return }
    guard
      let layout = CompletionLayout(
        viewport: viewport, caret: caret,
        listWidth: rows.isEmpty ? 0 : CGFloat(size) * 26,
        listHeight: CGFloat(min(10, rows.count)) * table.rowHeight, text: text,
        paired: !editor.completions.rows.isEmpty && editor.completions.signatureHelp != nil)
    else {
      if rows.isEmpty {
        panel.orderOut(nil)
      } else {
        editor.completions.closeList()
      }
      return
    }

    panel.setFrame(layout.frame, display: false)
    list.isHidden = rows.isEmpty
    if !rows.isEmpty {
      list.frame = layout.list
      table.tableColumns[0].width = layout.list.width
      table.sizeLastColumnToFit()
      table.scrollRowToVisible(selected)
    }
    divider.isHidden = !hasText || rows.isEmpty
    divider.frame = layout.divider
    help.isHidden = !hasText
    if let text, hasText {
      help.frame = layout.help
      documentation.display(text, size: help.contentSize)
      help.contentView.scroll(to: .zero)
      help.reflectScrolledClipView(help.contentView)
    }
    panel.orderFront(nil)
  }
}

final class CompletionDocumentation: NSTextView {
  func display(_ text: NSAttributedString, size: NSSize) {
    isEditable = false
    isSelectable = false
    isVerticallyResizable = true
    isHorizontallyResizable = false
    autoresizingMask = .width
    textContainerInset = NSSize(width: 8, height: 8)
    textContainer?.widthTracksTextView = true
    textContainer?.containerSize = NSSize(
      width: max(1, size.width - 16), height: CGFloat.greatestFiniteMagnitude)
    setFrameSize(size)
    textStorage?.setAttributedString(text)
    if let textContainer { layoutManager?.ensureLayout(for: textContainer) }
    sizeToFit()
  }
}

struct CompletionLayout {
  let frame: NSRect
  let list: NSRect
  let help: NSRect
  let divider: NSRect

  init?(
    viewport: NSRect, caret: NSRect, listWidth: CGFloat, listHeight: CGFloat,
    text: NSAttributedString?, paired: Bool = false
  ) {
    let below = caret.minY - viewport.minY - 4
    let above = viewport.maxY - caret.maxY - 4
    let signature = listWidth == 0
    var useBelow = below >= above
    var gap: CGFloat = 0
    var available = max(below, above)
    if paired {
      if min(above, below) >= 40 {
        useBelow = !signature
        available = useBelow ? below : above
      } else if available >= 84 {
        // Keep the signature nearest the caret when both panels share a side.
        let reserve = min(96, floor(available * 0.4) + 4)
        gap = signature ? 0 : reserve + 6
        available = signature ? reserve : available - gap
      } else if signature {
        return nil
      }
    }
    guard viewport.width >= 100, available >= 36, caret.midY >= viewport.minY,
      caret.midY <= viewport.maxY
    else { return nil }
    let docs = (text?.length ?? 0) > 0
    let both = docs && listWidth > 0
    let stacked = both && viewport.width < 540
    let width = min(listWidth, both && !stacked ? floor(viewport.width * 0.48) : viewport.width)
    let docWidth: CGFloat =
      !docs
      ? 0
      : stacked
        ? min(viewport.width, max(width, 370))
        : min(viewport.width - width, both ? 370 : 520)
    let measured =
      text?.boundingRect(
        with: NSSize(width: max(1, docWidth - 28), height: 10000),
        options: [.usesLineFragmentOrigin, .usesFontLeading]
      ).height ?? 0
    let docHeight =
      docs ? min(300, ceil(measured) + 22, stacked ? floor(available * 0.48) : available) : 0
    let listH = min(listHeight, stacked ? available - docHeight : available)
    let height = stacked ? listH + docHeight : max(listH, docHeight)
    let total = stacked ? docWidth : width + docWidth
    let x = max(viewport.minX, min(caret.minX - 24, viewport.maxX - total))
    let y = useBelow ? caret.minY - 4 - gap - height : caret.maxY + 4 + gap
    frame = NSRect(x: x, y: y, width: total, height: height)
    let listY = stacked && useBelow ? docHeight : 0
    list = NSRect(x: 0, y: listY, width: stacked ? total : width, height: stacked ? listH : height)
    help = NSRect(
      x: stacked ? 0 : width, y: stacked && !useBelow ? listH : 0,
      width: docWidth, height: stacked ? docHeight : height)
    divider =
      stacked
      ? NSRect(x: 0, y: max(list.minY, help.minY), width: total, height: 1)
      : NSRect(x: width, y: 0, width: 1, height: height)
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
    let available = min(
      width * 0.42,
      max(0, width - name.intrinsicContentSize.width - 8))
    let needed = ceil(info.intrinsicContentSize.width) + 6
    let suffix = available >= needed ? needed : 0
    info.isHidden = suffix == 0
    name.frame = NSRect(
      x: 27, y: floor(bounds.midY - name.intrinsicContentSize.height / 2), width: width - suffix,
      height: name.intrinsicContentSize.height)
    info.frame = NSRect(
      x: bounds.maxX - 9 - suffix, y: floor(bounds.midY - info.intrinsicContentSize.height / 2),
      width: suffix, height: info.intrinsicContentSize.height)
  }
}
