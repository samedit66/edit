import PluginAPI
import SwiftUI
import WebKit

public struct HTMLPreview: PluginAPI.PreviewProvider {
  public let id = "html.preview"
  public init() {}

  @MainActor public func preview(source: String, context: PluginContext) -> AnyView {
    let color = NSColor(context.accent).usingColorSpace(.sRGB) ?? .systemBlue
    let accent = [color.redComponent, color.greenComponent, color.blueComponent]
      .map { String(Int($0 * 255)) }.joined(separator: ",")
    return AnyView(HTMLView(source: source, fontSize: context.fontSize, accent: "rgb(\(accent))"))
  }
}

private struct HTMLView: NSViewRepresentable {
  let source: String
  let fontSize: Int
  let accent: String

  final class Coordinator: NSObject, WKNavigationDelegate {
    var page: String?

    @MainActor func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
      let url = action.request.url
      if action.navigationType == .other, url?.absoluteString == "about:blank",
        action.targetFrame?.isMainFrame == true
      {
        return .allow
      }
      if action.navigationType == .linkActivated, let url,
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
      {
        NSWorkspace.shared.open(url)
      }
      return .cancel
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeNSView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    let view = WKWebView(frame: .zero, configuration: configuration)
    view.navigationDelegate = context.coordinator
    return view
  }

  func updateNSView(_ view: WKWebView, context: Context) {
    let page = HTMLPreview.page(source, fontSize: fontSize, accent: accent)
    guard context.coordinator.page != page else { return }
    context.coordinator.page = page
    view.loadHTMLString(page, baseURL: nil)
  }
}

extension HTMLPreview {
  static func page(_ source: String, fontSize: Int, accent: String) -> String {
    """
    <!doctype html><meta charset="utf-8">
    <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
    <meta http-equiv="x-dns-prefetch-control" content="off">
    <meta name="referrer" content="no-referrer">
    <style>
    :root { color-scheme: dark; font: \(fontSize)px/1.5 -apple-system, sans-serif; background:#161c24; color:#f1f3f5 }
    body { max-width: 800px; margin:auto; padding: 28px; overflow-wrap:anywhere }
    a { color:\(accent) } pre,code,kbd { font-family: ui-monospace, monospace; background:#ffffff12; border-radius:5px }
    pre { padding:12px; overflow:auto } pre code { background:none }
    blockquote { margin-left:0; padding-left:1em; border-left:3px solid \(accent) }
    table { border-collapse:collapse } th,td { border:1px solid #ffffff44; padding:5px 10px }
    </style>
    \(source)
    """
  }
}
