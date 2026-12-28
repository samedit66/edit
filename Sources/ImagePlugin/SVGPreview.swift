import PluginAPI
import SwiftUI
import WebKit

public struct SVGPreview: PluginAPI.PreviewProvider {
  public let id = "svg.preview"
  public init() {}

  @MainActor public func preview(source: String, context: PluginContext) -> AnyView {
    AnyView(VectorView(source: source).id(source).foregroundStyle(context.text))
  }
}

@MainActor
final class SVGRenderer {
  private let browser: WKWebView

  init() {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = false
    browser = WKWebView(frame: .zero, configuration: configuration)
  }

  // Decode as an isolated image. Markup never becomes part of the browser document.
  func render(_ source: String, pixels: Int) async throws -> NSImage {
    let result = try await browser.callAsyncJavaScript(
      """
      const image = new Image();
      image.src = 'data:image/svg+xml;base64,' + encoded;
      await image.decode();
      const width = image.naturalWidth, height = image.naturalHeight;
      if (!width || !height) throw new Error('Empty SVG');
      const scale = limit / Math.max(width, height);
      const canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(width * scale));
      canvas.height = Math.max(1, Math.round(height * scale));
      canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height);
      return {width, height, png: canvas.toDataURL().split(',')[1]};
      """,
      arguments: [
        "encoded": Data(source.utf8).base64EncodedString(), "limit": min(4096, max(1, pixels)),
      ],
      in: nil, contentWorld: .defaultClient)
    guard let values = result as? [String: Any], let width = values["width"] as? Int,
      let height = values["height"] as? Int, let png = values["png"] as? String,
      let data = Data(base64Encoded: png), let image = NSImage(data: data)
    else { throw CocoaError(.fileReadCorruptFile) }
    image.size = NSSize(width: width, height: height)
    return image
  }
}

private struct VectorView: View {
  let source: String
  @EnvironmentObject private var controls: ImageControls
  @Environment(\.displayScale) private var displayScale
  @State private var image: NSImage?
  @State private var failed = false
  @State private var renderer: SVGRenderer?

  var body: some View {
    GeometryReader { area in
      let size = image?.size ?? area.size
      let viewport = max(area.size.width, area.size.height)
      let desired = controls.fitting ? viewport : max(size.width, size.height) * controls.scale
      let pixels = Int(min(4096, max(1, desired * displayScale)))
      Group {
        if let image {
          ImageCanvas(image: image, url: nil)
        } else if failed {
          ContentUnavailableView(
            "Couldn’t Render SVG", systemImage: "photo",
            description: Text("Switch to Source to check the SVG markup."))
        } else {
          ProgressView()
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: pixels) {
          do {
            if image != nil { try await Task.sleep(for: .milliseconds(150)) }
            let engine = renderer ?? SVGRenderer()
            renderer = engine
            let output = try await engine.render(source, pixels: pixels)
            try Task.checkCancellation()
            image = output
          } catch {
            if !Task.isCancelled { failed = true }
          }
        }
    }
  }
}
