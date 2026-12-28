import AppKit
import PluginAPI
import SwiftUI
import Testing

@testable import ImagePlugin
@testable import edit

extension ProjectTests {
  fileprivate func writeImage(_ url: URL, type: String = "public.png", orientation: Int = 1) throws
  {
    let bitmap = try #require(
      CGContext(
        data: nil, width: 120, height: 60, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(bitmap.makeImage())
    let output = try #require(
      CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil))
    CGImageDestinationAddImage(
      output, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    #expect(CGImageDestinationFinalize(output))
  }

  @Test @MainActor func imageSession() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    for ext in [
      "PNG", "apng", "jpg", "jpeg", "webp", "avif", "gif", "heic", "heif", "bmp", "tif", "tiff",
      "ico",
      "icns",
    ] {
      #expect(
        model.registry.resolve(root.appendingPathComponent("asset." + ext))?.viewer is ImageViewer)
    }
    let url = root.appendingPathComponent("asset.PNG")
    try writeImage(url)
    try model.start(Target(url.path))
    #expect(model.showingImage)
    #expect(!model.canSave)
    let font = model.fontSize
    model.larger()
    model.smaller()
    model.resetSize()
    #expect(model.fontSize == font)
    model.viewBytes()
    #expect(model.canReturnToImage)
    #expect(model.raw?.data == (try? Data(contentsOf: url)))
    model.open(url)
    #expect(model.viewer?.url == url)
    model.closeFile()
    try Data("invalid".utf8).write(to: url)
    model.open(url)
    #expect(model.unsupported == url)
    model.viewBytes()
    #expect(model.raw?.data == Data("invalid".utf8))
  }

  @Test func imageResolutionAndOrientation() async throws {
    defer { cleanup() }
    let url = root.appendingPathComponent("photo.jpg")
    try writeImage(url, type: "public.jpeg", orientation: 6)
    let thumbnail = try await ImageLoader(url).load(pixels: 40)
    #expect(thumbnail.size == CGSize(width: 60, height: 120))
    #expect(thumbnail.image.width == 20)
    #expect(thumbnail.image.height == 40)
    #expect(thumbnail.format == "JPEG")
    let full = try await ImageLoader(url).load(pixels: 500)
    #expect(full.resolution == 120)
    let count = try Data(contentsOf: url).count
    #expect(full.bytes == Int64(count))
  }

  @Test @MainActor func svgSession() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let url = root.appendingPathComponent("logo.svg")
    let source =
      #"<svg xmlns="http://www.w3.org/2000/svg" width="48" height="24"><circle r="8"/></svg>"#
    try Data(source.utf8).write(to: url)
    let model = Workspace(root: root)
    model.open(url)
    #expect(model.language?.syntax?.id == "xml.syntax")
    #expect(model.canPreview)
    model.switchView(preview: true)
    #expect(model.showingImage)
    model.switchView(preview: false)
    #expect(model.canSave)
    #expect(model.editor.string == source)
  }
}

@Test @MainActor func imageCanvasFit() {
  _ = NSApplication.shared
  let scroll = ImageScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
  scroll.display(NSImage(size: NSSize(width: 800, height: 300)))
  #expect(abs(scroll.magnification - 0.5) < 0.001)
  scroll.setFrameSize(NSSize(width: 200, height: 300))
  #expect(abs(scroll.magnification - 0.25) < 0.001)
  scroll.zoom(to: 2)
  scroll.setFrameSize(NSSize(width: 500, height: 300))
  #expect(scroll.magnification == 2)
  scroll.display(NSImage(size: NSSize(width: 20, height: 30)))
  #expect(scroll.magnification == 1)
  #expect(abs(scroll.contentView.bounds.midX - 10) < 1)
}

private func fixtureImage(_ name: String) -> URL {
  URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("Fixtures/Images/").appendingPathComponent(name)
}

@MainActor private func sample(_ image: CGImage, x: Int = 20, y: Int = 20) throws -> NSColor {
  let bitmap = NSBitmapImageRep(cgImage: image)
  return try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
}

extension ProjectTests {
  @Test @MainActor func decodeImageFormats() async throws {
    defer { cleanup() }
    let fixtures = [
      ("red.png", "png", "PNG"), ("red.jpeg", "jpg jpeg", "JPEG"),
      ("motion.webp", "webp", "WebP"), ("motion.gif", "gif", "GIF"),
      ("motion.apng", "apng png", "APNG"), ("red.heic", "heic", "HEIC"),
      ("red.heic", "heif", "HEIF"),
      ("red.bmp", "bmp", "BMP"), ("red.avif", "avif", "AVIF"),
      ("red.tiff", "tif tiff", "TIFF"), ("red.ico", "ico", "ICO"), ("red.icns", "icns", "ICNS"),
    ]
    for (name, extensions, format) in fixtures {
      for ext in extensions.split(separator: " ") {
        let url = root.appendingPathComponent(name + "." + ext)
        try FileManager.default.copyItem(at: fixtureImage(name), to: url)
        let viewer = try #require(ExtensionRegistry.builtins.resolve(url)?.viewer)
        let opened = try viewer.open(url)
        #expect(opened != nil, "\(name)")
        let loader = ImageLoader(url)
        let first = try await loader.load(pixels: 64)
        #expect(first.format == format, "\(name)")
        #expect(first.size == CGSize(width: 64, height: 64), "\(name)")
        let red = try sample(first.image)
        #expect(red.redComponent > 0.8 && red.blueComponent < 0.2, "\(name)")
        if name.hasPrefix("motion") {
          #expect(first.count == 2)
          #expect(abs(first.delay - 0.2) < 0.001)
          let second = try await loader.load(pixels: 32, frame: 1)
          let blue = try sample(second.image)
          #expect(blue.blueComponent > 0.8 && blue.redComponent < 0.2, "\(name)")
          #expect(second.resolution == 32)
          var playback = Playback()
          #expect(playback.next(after: first) == nil)
          playback.toggle()
          let next = playback.next(after: first)
          #expect(next == 1)
          playback.toggle()
          let paused = playback.next(after: second)
          #expect(paused == nil)
          playback.toggle()
          let loop = playback.next(after: second)
          #expect(loop == (format == "APNG" ? nil : 0))
        } else {
          #expect(first.count == 1)
        }
      }
    }
  }
}

@Suite(.serialized) @MainActor
struct ImageWindowTests {
  @Test @MainActor func imageReload() async throws {
    let project = try ProjectTests()
    defer { project.cleanup() }
    let root = project.root
    _ = NSApplication.shared
    let url = root.appendingPathComponent("asset.png")
    try project.writeImage(url)
    let model = Workspace(root: root)
    model.open(url)
    let viewer = try #require(model.viewer)
    let view = viewer.view(PluginContext(fontSize: 16, accent: .blue))
      .environmentObject(model.imageControls)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
      styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = NSHostingView(rootView: view)
    window.orderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
    }
    func size() -> NSSize? { model.imageControls.canvas?.documentView?.frame.size }
    for _ in 0..<100 where size() == nil { try await Task.sleep(for: .milliseconds(50)) }
    try #require(size() == NSSize(width: 120, height: 60))
    model.larger()
    #expect(model.imageControls.canvas?.magnification == 1.25)
    try project.writeImage(url, type: "public.jpeg", orientation: 6)
    for _ in 0..<100 where size()?.width != 60 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(size() == NSSize(width: 60, height: 120))
  }

  @Test func complexSVG() async throws {
    _ = NSApplication.shared
    let renderer = SVGRenderer()
    let svg = ##"""
      <svg xmlns="http://www.w3.org/2000/svg" width="100" height="50" viewBox="0 0 200 100">
        <style>.paint { fill: url(#gradient) }</style>
        <defs>
          <linearGradient id="gradient"><stop stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient>
          <mask id="cut"><rect width="200" height="100" fill="white"/><circle cx="100" cy="50" r="20"/></mask>
          <rect id="shape" class="paint" width="200" height="100"/>
        </defs>
        <use href="#shape" mask="url(#cut)"/>
      </svg>
      """##
    let result = try await renderer.render(svg, pixels: 200)
    #expect(result.size == CGSize(width: 100, height: 50))
    let rep = try #require(result.representations.first as? NSBitmapImageRep)
    let image = try #require(rep.cgImage)
    #expect(image.width == 200)
    let left = try sample(image, x: 10, y: 50)
    let right = try sample(image, x: 190, y: 50)
    let middle = try sample(image, x: 100, y: 50)
    #expect(left.redComponent > 0.8)
    #expect(right.blueComponent > 0.8)
    #expect(middle.alphaComponent < 0.1)
    let icon = try await renderer.render(
      #"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="10"/></svg>"#,
      pixels: 96)
    #expect(icon.size.width == icon.size.height)
    do {
      _ = try await renderer.render("<svg><broken>", pixels: 200)
      Issue.record("Malformed SVG was accepted")
    } catch {}
  }

  @Test func pixelGridAndBackgrounds() throws {
    _ = NSApplication.shared
    let scroll = ImageScrollView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
    let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { _ in
      NSColor.red.setFill()
      NSRect(x: 0, y: 0, width: 2, height: 4).fill()
      return true
    }
    scroll.display(image)
    let picture = try #require(scroll.documentView)
    func render(_ background: ImageBackground, scale: Int) throws -> CGImage {
      scroll.appearance(background: background, pixels: true)
      scroll.zoom(to: CGFloat(scale))
      let rep = try #require(
        NSBitmapImageRep(
          bitmapDataPlanes: nil, pixelsWide: scale * 4,
          pixelsHigh: scale * 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
          isPlanar: false,
          colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
      let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
      NSGraphicsContext.saveGraphicsState()
      defer { NSGraphicsContext.restoreGraphicsState() }
      NSGraphicsContext.current = context
      context.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
      picture.draw(picture.bounds)
      return try #require(rep.cgImage)
    }
    let light = try render(.white, scale: 4)
    let dark = try render(.black, scale: 4)
    let squares = try render(.checkerboard, scale: 4)
    let grid = try render(.white, scale: 8)
    let white = try sample(light, x: 12, y: 5)
    let black = try sample(dark, x: 12, y: 5)
    let gray = try sample(squares, x: 12, y: 5)
    let edge = try sample(grid, x: 24, y: 12)
    let center = try sample(grid, x: 28, y: 12)
    #expect(white.redComponent > 0.95)
    #expect(black.redComponent < 0.05)
    #expect(gray.redComponent > 0.4 && gray.redComponent < 0.9)
    #expect(edge.redComponent < center.redComponent)
  }

  @Test func animatedImageWindow() async throws {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    _ = NSApplication.shared
    let controls = ImageControls()
    let open = try #require(try ImageViewer().open(fixtureImage("motion.gif")))
    let view = open(PluginContext(fontSize: 16, accent: .blue))
      .environmentObject(controls)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
      styleMask: .titled, backing: .buffered, defer: false)
    window.contentView = NSHostingView(rootView: view)
    window.orderFront(nil)
    defer {
      window.orderOut(nil)
      window.contentView = nil
    }
    var sawRed = false
    var sawBlue = false
    for _ in 0..<80 {
      if let image = (controls.canvas?.documentView as? NSImageView)?.image,
        let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
      {
        let color = try sample(cg)
        sawRed = sawRed || color.redComponent > 0.8
        sawBlue = sawBlue || color.blueComponent > 0.8
        if sawRed && sawBlue { break }
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(sawRed && sawBlue)
  }
}
