import PluginAPI
import SwiftUI
import WebKit

// Resolve both Markdown and embedded HTML URLs against a virtual project origin.
// WebKit never receives file:// access to the project.
struct MarkdownFiles: Sendable {
  let root: URL?
  let base: URL

  init(root: URL?, file: URL?) {
    self.root = root?.standardizedFileURL.resolvingSymlinksInPath()
    let origin = URL(string: "edit-md://project/")!
    if let root = self.root, let file = file?.standardizedFileURL.resolvingSymlinksInPath(),
      file.pathComponents.starts(with: root.pathComponents)
    {
      base = origin.appending(
        path: file.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/"))
    } else {
      base = origin.appending(path: "preview.md")
    }
  }

  func resolve(_ url: URL) -> URL? {
    guard url.scheme == base.scheme, url.host == base.host, let root,
      !url.path.contains("\0")
    else { return nil }
    let file = root.appending(path: url.path).standardizedFileURL.resolvingSymlinksInPath()
    guard file.pathComponents.starts(with: root.pathComponents),
      (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else { return nil }
    return file
  }

  func image(_ url: URL) throws -> (Data, String) {
    let formats = [
      "jpg": "jpeg", "jpeg": "jpeg", "png": "png", "gif": "gif",
      "webp": "webp", "svg": "svg+xml",
    ]
    guard let file = resolve(url), let format = formats[file.pathExtension.lowercased()]
    else { throw URLError(.fileDoesNotExist) }
    return (try Data(contentsOf: file), "image/" + format)
  }
}

struct MarkdownBrowser: NSViewRepresentable {
  let html: String
  let plugin: PluginContext

  @MainActor
  final class Coordinator: NSObject, WKNavigationDelegate, WKURLSchemeHandler,
    WKScriptMessageHandler
  {
    let files: MarkdownFiles
    let openFile: (@MainActor (URL, String?) -> Void)?
    var page: String?
    var fragment: String?
    private var loads: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(_ plugin: PluginContext) {
      files = MarkdownFiles(root: plugin.root, file: plugin.file)
      openFile = plugin.openFile
      fragment = plugin.fragment
    }

    func webView(_ view: WKWebView, start task: any WKURLSchemeTask) {
      let key = ObjectIdentifier(task)
      guard let url = task.request.url else { return task.didFailWithError(URLError(.badURL)) }
      loads[key] = Task {
        defer { loads[key] = nil }
        do {
          let (data, mime) = try await Task.detached { [files] in try files.image(url) }.value
          guard !Task.isCancelled else { return }
          task.didReceive(
            URLResponse(
              url: url, mimeType: mime, expectedContentLength: data.count,
              textEncodingName: nil))
          task.didReceive(data)
          task.didFinish()
        } catch {
          if !Task.isCancelled { task.didFailWithError(error) }
        }
      }
    }

    func webView(_ view: WKWebView, stop task: any WKURLSchemeTask) {
      loads.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }

    func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction) async
      -> WKNavigationActionPolicy
    {
      guard let url = action.request.url else { return .cancel }
      if action.navigationType == .other, action.targetFrame?.isMainFrame == true,
        url.absoluteString == "about:blank" || url == files.base
      {
        return .allow
      }
      guard action.navigationType == .linkActivated else { return .cancel }
      if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
        NSWorkspace.shared.open(url)
      } else if url.scheme == files.base.scheme, url.host == files.base.host {
        let anchor = url.fragment(percentEncoded: false)
        if url.path == files.base.path {
          scroll(view, to: anchor ?? "")
        } else if let file = files.resolve(url) {
          openFile?(file, anchor)
        }
      }
      return .cancel
    }

    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
      if let fragment {
        scroll(view, to: fragment)
        self.fragment = nil
      }
    }

    private func scroll(_ view: WKWebView, to anchor: String) {
      view.callAsyncJavaScript(
        """
        const target = document.getElementById(anchor) || document.getElementsByName(anchor)[0];
        if (target) {
          for (let p = target.parentElement; p; p = p.parentElement)
            if (p.tagName === 'DETAILS') p.open = true;
          target.scrollIntoView();
        } else if (!anchor || anchor === 'top') window.scrollTo(0, 0);
        """, arguments: ["anchor": anchor], in: nil, in: .defaultClient, completionHandler: nil)
    }

    func userContentController(
      _ controller: WKUserContentController, didReceive message: WKScriptMessage
    ) {
      guard message.frameInfo.isMainFrame, let code = message.body as? String else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(code, forType: .string)
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(plugin) }

  func makeNSView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.defaultWebpagePreferences.allowsContentJavaScript = false
    config.setURLSchemeHandler(context.coordinator, forURLScheme: "edit-md")
    config.userContentController.add(
      context.coordinator, contentWorld: .defaultClient, name: "copyCode")
    config.userContentController.addUserScript(
      WKUserScript(
        source: Self.controls, injectionTime: .atDocumentEnd, forMainFrameOnly: true,
        in: .defaultClient))
    let view = WKWebView(frame: .zero, configuration: config)
    view.navigationDelegate = context.coordinator
    return view
  }

  func updateNSView(_ view: WKWebView, context: Context) {
    let page = Self.page(html, plugin)
    guard context.coordinator.page != page else { return }
    context.coordinator.page = page
    view.loadHTMLString(page, baseURL: context.coordinator.files.base)
  }

  // Only this isolated client script can request a copy. Document scripts remain disabled.
  static let controls = #"""
    const used = new Set();
    for (const h of document.querySelectorAll('h1,h2,h3,h4,h5,h6')) {
      const slug = h.textContent.trim().toLowerCase().replace(/[^\p{L}\p{M}\p{N}_ -]/gu,'').replace(/ /g,'-');
      let id = h.id || slug, i = 0;
      while (used.has(id)) id = slug + '-' + (++i);
      used.add(id);
      h.id = id;
    }
    for (const code of document.querySelectorAll('pre > code')) {
      const box = document.createElement('div');
      box.className = 'code-block';
      const pre = code.parentElement;
      pre.replaceWith(box);
      const button = document.createElement('button');
      button.type = 'button';
      button.textContent = 'Copy';
      button.addEventListener('click', event => {
        if (!event.isTrusted) return;
        window.webkit.messageHandlers.copyCode.postMessage(code.textContent);
        button.textContent = 'Copied';
        setTimeout(() => button.textContent = 'Copy', 1200);
      });
      box.append(pre, button);
    }
    """#
}
