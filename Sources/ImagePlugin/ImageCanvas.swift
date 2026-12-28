import SwiftUI

enum ImageBackground: String, CaseIterable {
  case checkerboard = "Checkerboard"
  case white = "White"
  case black = "Black"
}

@MainActor
public final class ImageControls: ObservableObject {
  @Published var scale: CGFloat = 1
  @Published var fitting = true
  @Published var background = ImageBackground.checkerboard
  @Published var pixels = false
  weak var canvas: ImageScrollView?

  public init() {}
  public func zoom(by factor: CGFloat) {
    guard let canvas else { return }
    canvas.zoom(to: canvas.magnification * factor)
  }
  public func actualSize() { canvas?.zoom(to: 1) }
}

public struct ImageTools: View {
  @ObservedObject var controls: ImageControls

  let raster: Bool
  public init(_ controls: ImageControls, raster: Bool) {
    self.controls = controls
    self.raster = raster
  }

  public var body: some View {
    HStack(spacing: 6) {
      Menu {
        Picker("Background", selection: $controls.background) {
          ForEach(ImageBackground.allCases, id: \.self) { background in
            Text(background.rawValue).tag(background)
          }
        }.pickerStyle(.inline)
      } label: {
        Image(systemName: "circle.lefthalf.filled")
      }.menuStyle(.borderlessButton).fixedSize().help("Image Background")
      if raster {
        Button {
          controls.pixels.toggle()
          if controls.pixels && controls.scale < 8 { controls.canvas?.zoom(to: 8) }
        } label: {
          Image(systemName: "grid").foregroundStyle(
            controls.pixels ? Color.accentColor : Color.primary)
        }.help(controls.pixels ? "Disable Pixel Mode" : "Pixel Mode (Grid at 800% or Higher)")
      }
      Button {
        controls.zoom(by: 0.8)
      } label: {
        Image(systemName: "minus")
      }.help("Zoom Out (⌘−)")
      Button(Double(controls.scale).formatted(.percent.precision(.fractionLength(0...1)))) {
        controls.actualSize()
      }.monospacedDigit().help("Actual Size (⌘0)")
      Button {
        controls.zoom(by: 1.25)
      } label: {
        Image(systemName: "plus")
      }.help("Zoom In (⌘+)")
      Button("Fit") { controls.canvas?.fit() }
        .foregroundStyle(controls.fitting ? Color.accentColor : Color.primary)
        .help("Fit Image to Window")
    }.fixedSize()
  }
}

struct ImageCanvas: NSViewRepresentable {
  let image: NSImage
  let url: URL?
  @EnvironmentObject var controls: ImageControls

  func makeNSView(context: Context) -> ImageScrollView {
    let scroll = ImageScrollView()
    scroll.controls = controls
    controls.canvas = scroll
    scroll.url = url
    return scroll
  }

  func updateNSView(_ scroll: ImageScrollView, context: Context) {
    scroll.appearance(background: controls.background, pixels: url != nil && controls.pixels)
    scroll.display(image)
  }
}

private final class CenteredClip: NSClipView {
  override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
    var rect = super.constrainBoundsRect(proposedBounds)
    guard let size = documentView?.frame.size else { return rect }
    if rect.width > size.width { rect.origin.x = (size.width - rect.width) / 2 }
    if rect.height > size.height { rect.origin.y = (size.height - rect.height) / 2 }
    return rect
  }
}

private final class Picture: NSImageView {
  private static let squares = NSColor(
    patternImage: NSImage(
      size: NSSize(width: 20, height: 20),
      flipped: false
    ) { rect in
      NSColor(white: 0.65, alpha: 1).setFill()
      rect.fill()
      NSColor(white: 0.8, alpha: 1).setFill()
      NSRect(x: 0, y: 0, width: 10, height: 10).fill()
      NSRect(x: 10, y: 10, width: 10, height: 10).fill()
      return true
    })

  var background = ImageBackground.checkerboard
  var pixels = false

  override func draw(_ dirtyRect: NSRect) {
    let color: NSColor =
      switch background {
      case .checkerboard: Self.squares
      case .white: .white
      case .black: .black
      }
    color.setFill()
    dirtyRect.fill()
    guard pixels else {
      super.draw(dirtyRect)
      return
    }
    image?.draw(
      in: bounds, from: .zero, operation: .sourceOver, fraction: 1,
      respectFlipped: true, hints: [.interpolation: NSImageInterpolation.none.rawValue])
    let scale = enclosingScrollView?.magnification ?? 1
    guard scale >= 8 else { return }
    let grid = NSBezierPath()
    for x in stride(from: floor(dirtyRect.minX), through: ceil(dirtyRect.maxX), by: 1) {
      grid.move(to: NSPoint(x: x, y: dirtyRect.minY))
      grid.line(to: NSPoint(x: x, y: dirtyRect.maxY))
    }
    for y in stride(from: floor(dirtyRect.minY), through: ceil(dirtyRect.maxY), by: 1) {
      grid.move(to: NSPoint(x: dirtyRect.minX, y: y))
      grid.line(to: NSPoint(x: dirtyRect.maxX, y: y))
    }
    NSColor.gray.withAlphaComponent(0.65).setStroke()
    grid.lineWidth = 1 / scale
    grid.stroke()
  }
}

final class ImageScrollView: NSScrollView {
  weak var controls: ImageControls?
  var url: URL?
  private let picture = Picture()
  private var fitting = true

  override init(frame: NSRect) {
    super.init(frame: frame)
    contentView = CenteredClip()
    drawsBackground = false
    allowsMagnification = true
    minMagnification = 0.0001
    maxMagnification = 32
    picture.imageScaling = .scaleAxesIndependently
    documentView = picture
  }

  required init?(coder: NSCoder) { nil }

  override var acceptsFirstResponder: Bool { true }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    window?.makeFirstResponder(self)
    if fitting { fit() }
  }

  @objc func copy(_ sender: Any?) {
    guard let image = url.flatMap(NSImage.init(contentsOf:)) ?? picture.image else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([image])
  }

  func appearance(background: ImageBackground, pixels: Bool) {
    guard picture.background != background || picture.pixels != pixels else { return }
    picture.background = background
    picture.pixels = pixels
    picture.needsDisplay = true
  }

  func display(_ image: NSImage) {
    guard picture.image !== image else { return }
    let resized = picture.frame.size != image.size
    picture.image = image
    picture.setFrameSize(image.size)
    if resized { fit() }
  }

  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    if fitting { fit() }
  }

  func fit() {
    let size = picture.frame.size
    guard size.width > 0, size.height > 0, contentSize.width > 0, contentSize.height > 0 else {
      return
    }
    zoom(to: min(1, contentSize.width / size.width, contentSize.height / size.height), fit: true)
  }

  func zoom(to scale: CGFloat, fit: Bool = false) {
    fitting = fit
    let visible = contentView.bounds
    let center = fit ? picture.bounds : visible
    setMagnification(
      min(max(scale, minMagnification), maxMagnification),
      centeredAt: NSPoint(x: center.midX, y: center.midY))
    contentView.scroll(to: contentView.constrainBoundsRect(contentView.bounds).origin)
    publish()
  }

  override func magnify(with event: NSEvent) {
    fitting = false
    super.magnify(with: event)
    publish()
  }

  private func publish() {
    if picture.pixels { picture.needsDisplay = true }
    DispatchQueue.main.async { [weak self] in
      guard let self, let controls, controls.canvas === self else { return }
      if controls.scale != magnification { controls.scale = magnification }
      if controls.fitting != fitting { controls.fitting = fitting }
    }
  }
}
