import PluginAPI
import SwiftUI
import WebKit

public struct MarkdownPreview: PluginAPI.PreviewProvider {
  public let id = "markdown.preview"
  public init() {}

  @MainActor public func preview(source: String, context: PluginContext) -> AnyView {
    AnyView(MarkdownView(source: source, context: context))
  }
}

private struct MarkdownView: View {
  let source: String
  let context: PluginContext
  @State private var html: String?

  var body: some View {
    Group {
      if let html {
        MarkdownBrowser(html: html, plugin: context)
      } else {
        ProgressView()
      }
    }
    .task(id: source) {
      let job = Task.detached(priority: .userInitiated) { [source, highlight = context.highlight] in
        MarkdownHTML.render(source, highlight: highlight)
      }
      let result = await withTaskCancellationHandler {
        await job.value
      } onCancel: {
        job.cancel()
      }
      if !Task.isCancelled { html = result }
    }
  }
}
