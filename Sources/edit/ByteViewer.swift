import SwiftUI

struct UnsupportedFile: View {
  let url: URL
  let theme: Theme
  @ObservedObject var model: Workspace
  @State private var checking = false

  var body: some View {
    VStack(spacing: 18) {
      ZStack {
        Image(systemName: "doc").font(.system(size: 44, weight: .light))
        Image(systemName: "questionmark").font(.system(size: 16)).offset(y: 7)
      }
      .foregroundStyle(theme.warning)
      Text(model.needsTextCheck ? "Large File" : "Unsupported File Type").font(
        .title.weight(.semibold))
      VStack(spacing: 4) {
        Text(url.lastPathComponent)
        if model.needsTextCheck {
          Text(
            "Check Text loads the entire file into memory and opens it for editing if it’s UTF-8 text."
          )
        } else {
          Text("edit couldn’t recognize this file as text. You can view its raw bytes.")
        }
      }.foregroundStyle(.secondary).multilineTextAlignment(.center)
      HStack(spacing: 12) {
        Button("Cancel", action: model.cancelPreview).keyboardShortcut(.cancelAction)
        if model.needsTextCheck {
          Button(checking ? "Checking…" : "Check Text") { checking = true }
            .disabled(checking)
        }
        primary("View Raw Bytes") { model.viewBytes() }
      }.controlSize(.large).buttonStyle(.bordered)
    }.padding(24)
      .task(id: checking) {
        guard checking else { return }
        await model.checkText()
        checking = false
      }
  }

  private func primary(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).foregroundStyle(theme.background)
        .padding(.horizontal, 15).frame(height: 28)
        .background(theme.accent, in: Capsule())
    }.buttonStyle(.plain)
  }
}

struct ByteViewer: View {
  let page: BytePage
  let theme: Theme
  @ObservedObject var model: Workspace

  var body: some View {
    VStack(spacing: 0) {
      if page.length == 0 {
        Text("Empty File").foregroundStyle(.secondary)
      } else {
        ByteText(page: page, theme: theme, size: model.fontSize)
          .id(page.offset)
      }
      if page.length > BytePage.size {
        HStack {
          Button {
            model.viewBytes(at: page.offset - BytePage.size)
          } label: {
            Image(systemName: "chevron.left")
          }
          .disabled(page.offset == 0).help("Previous Page")
          Text(
            "Page \(page.offset / BytePage.size + 1) of \((page.length - 1) / BytePage.size + 1)"
          )
          .monospacedDigit()
          Button {
            model.viewBytes(at: page.offset + BytePage.size)
          } label: {
            Image(systemName: "chevron.right")
          }
          .disabled(page.offset + BytePage.size >= page.length).help("Next Page")
        }.padding(6)
      }
    }
  }
}

private struct ByteText: NSViewRepresentable {
  let page: BytePage
  let theme: Theme
  let size: Int

  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    scroll.hasHorizontalScroller = true
    let view = scroll.documentView as! NSTextView
    view.isEditable = false
    view.isSelectable = true
    view.isRichText = false
    view.isHorizontallyResizable = true
    view.textContainer?.widthTracksTextView = false
    view.textContainer?.containerSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    view.textContainerInset = NSSize(width: 14, height: 16)
    return scroll
  }

  func updateNSView(_ scroll: NSScrollView, context: Context) {
    guard let view = scroll.documentView as? NSTextView,
      view.font?.pointSize != CGFloat(size) || view.backgroundColor != NSColor(theme.background)
    else { return }
    let selection = view.selectedRange()
    let text = NSMutableAttributedString()
    // Fira Code draws ASCII sequences like <=> as a single arrow by default.
    let base = Typography.font(size)
    let descriptor = base.fontDescriptor.addingAttributes([
      .featureSettings: [
        [
          NSFontDescriptor.FeatureKey.typeIdentifier: kContextualAlternatesType,
          NSFontDescriptor.FeatureKey.selectorIdentifier: kContextualAlternatesOffSelector,
        ]
      ]
    ])
    let font = NSFont(descriptor: descriptor, size: base.pointSize) ?? base
    func append(_ value: String, _ color: Color) {
      text.append(
        NSAttributedString(
          string: value,
          attributes: [
            .font: font, .foregroundColor: NSColor(color), .ligature: 0,
          ]))
    }
    let addressWidth = page.offsetWidth + 3
    append(
      "Offset".padding(toLength: addressWidth, withPad: " ", startingAt: 0)
        + "Hex".padding(toLength: 51, withPad: " ", startingAt: 0) + "ASCII\n\n", theme.text)
    for index in stride(from: 0, to: page.data.count, by: 16) {
      let row = page.row(at: index)
      append(row.address + "   ", theme.accent)
      append(row.hex.padding(toLength: 51, withPad: " ", startingAt: 0), theme.text)
      append(row.ascii + "\n", theme.accent)
    }
    scroll.backgroundColor = NSColor(theme.background)
    view.backgroundColor = scroll.backgroundColor
    view.selectedTextAttributes = [.backgroundColor: NSColor(theme.selection)]
    view.textStorage?.setAttributedString(text)
    view.setSelectedRange(selection)
  }
}
