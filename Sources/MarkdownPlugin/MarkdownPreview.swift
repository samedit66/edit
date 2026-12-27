import HTMLPlugin
import PluginAPI
import SwiftUI

public struct MarkdownPreview: PluginAPI.PreviewProvider {
  public let id = "markdown.preview"
  public init() {}

  @MainActor public func preview(source: String, context: PluginContext) -> AnyView {
    AnyView(MarkdownView(source: source, context: context))
  }
}

struct Block: Identifiable {
  let id: Int
  var text: AttributedString
  var heading: Int?
  var marker = ""
  var quote = false
  var code = false
  var rule = false
  var depth = 0

  static func parse(_ source: String) -> [Self] {
    guard let markdown = try? AttributedString(markdown: source) else {
      return [Block(id: 0, text: AttributedString(source))]
    }
    var blocks: [Self] = []
    for (intent, range) in markdown.runs[\.presentationIntent] {
      var block = Block(id: blocks.count, text: AttributedString(markdown[range]))
      var ordinal: Int?
      for component in intent?.components ?? [] {
        switch component.kind {
        case .header(let level): block.heading = level
        case .blockQuote: block.quote = true
        case .codeBlock: block.code = true
        case .thematicBreak: block.rule = true
        case .listItem(let index): ordinal = index
        case .orderedList, .unorderedList:
          if block.depth == 0 {
            block.marker = component.kind == .orderedList ? "\(ordinal ?? 1)." : "•"
          }
          block.depth += 1
        default: break
        }
      }
      if block.code {
        var code = String(block.text.characters)
        if code.last?.isNewline == true { code.removeLast() }
        block.text = AttributedString(code)
      }
      blocks.append(block)
    }
    return blocks
  }
}

private struct MarkdownView: View {
  let source: String
  let context: PluginContext
  @State private var blocks: [Block] = []

  @State private var html: String?

  var body: some View {
    Group {
      if let html {
        HTMLPreview().preview(source: html, context: context)
      } else {
        nativePreview
      }
    }
    .task(id: source) {
      let job = Task.detached(priority: .userInitiated) { [source] in
        let blocks = Block.parse(source)
        return (blocks, Block.htmlPreview(blocks))
      }
      let result = await job.value
      if !Task.isCancelled { (blocks, html) = result }
    }
  }

  private var nativePreview: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        ForEach(blocks) { block in
          if block.rule {
            Divider()
          } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              if block.quote { Text("▏").foregroundStyle(context.accent) }
              if !block.marker.isEmpty { Text(block.marker).foregroundStyle(context.accent) }
              Text(block.text)
                .font(font(for: block))
                .lineSpacing(4)
                .padding(block.code ? 12 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                  block.code ? Color.white.opacity(0.06) : .clear,
                  in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(.leading, CGFloat(max(0, block.depth - 1)) * 20)
            .padding(.top, block.heading != nil && block.id != 0 ? 10 : 0)
          }
        }
      }
      .textSelection(.enabled)
      .padding(28)
      .frame(maxWidth: 850)
    }
    .environment(
      \.openURL,
      OpenURLAction { url in
        ["https", "http"].contains(url.scheme?.lowercased()) ? .systemAction : .discarded
      }
    )

  }

  private func font(for block: Block) -> Font {
    let size = CGFloat(context.fontSize)
    if let level = block.heading {
      return .system(size: size * max(1.05, 2.15 - CGFloat(level) * 0.25), weight: .semibold)
    }
    return .system(size: size, design: block.code ? .monospaced : .default)
  }
}
