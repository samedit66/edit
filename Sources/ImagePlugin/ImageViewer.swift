import PluginAPI
import SwiftUI

public struct ImageViewer: ViewerProvider {
  public let id = "image.viewer"
  public init() {}

  @MainActor public func open(_ url: URL) throws -> (@MainActor (PluginContext) -> AnyView)? {
    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let type = CGImageSourceGetType(source) as String?, ImageLoader.formats[type] != nil
    else { return nil }
    return { context in AnyView(RasterView(url: url).foregroundStyle(context.text)) }
  }
}

private struct RasterView: View {
  let url: URL
  @Environment(\.displayScale) private var displayScale
  @EnvironmentObject private var controls: ImageControls
  @State private var raster: Raster?
  @State private var image: NSImage?
  @State private var failed = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var loader: ImageLoader
  @State private var playback = Playback()

  init(url: URL) {
    self.url = url
    _loader = State(initialValue: ImageLoader(url))
  }

  private struct Request: Equatable {
    let loader: ObjectIdentifier
    let playing: Bool
    let pixels: Int
  }

  private func target(_ area: CGSize) -> Int {
    let viewport = max(area.width, area.height)
    guard let raster else { return max(1, Int(viewport * displayScale)) }
    let desired = controls.fitting ? viewport : CGFloat(raster.fullSize) * controls.scale
    return max(raster.resolution, min(raster.fullSize, Int(desired * displayScale)))
  }

  var body: some View {
    GeometryReader { area in
      let request = Request(
        loader: ObjectIdentifier(loader), playing: playback.playing, pixels: target(area.size))
      VStack(spacing: 0) {
        if let image, let raster {
          ImageCanvas(image: image, url: url)
          HStack {
            if raster.count > 1 {
              Button {
                playback.toggle()
              } label: {
                Label(
                  playback.playing ? "Pause" : "Play",
                  systemImage: playback.playing ? "pause.fill" : "play.fill")
              }.help(playback.playing ? "Pause Animation" : "Play Animation")
              Text("\(raster.frame + 1) / \(raster.count)").monospacedDigit()
            }
            Text(raster.format)
            Text(verbatim: "\(Int(raster.size.width)) × \(Int(raster.size.height))")
            Text(ByteCountFormatter.string(fromByteCount: raster.bytes, countStyle: .file))
          }.font(.caption).padding(6)
        } else if failed {
          ContentUnavailableView(
            "Couldn’t Load Image", systemImage: "photo",
            description: Text("The file may be damaged or unsupported. Try View Raw Bytes."))
        } else {
          ProgressView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .task(id: request) {
        do {
          if request.playing && playback.finished {
            try await display(frame: 0, pixels: request.pixels)
            playback = Playback(playing: true)
          } else if request.pixels > (raster?.resolution ?? 0) {
            if raster != nil { try await Task.sleep(for: .milliseconds(120)) }
            try await display(frame: raster?.frame ?? 0, pixels: request.pixels)
          }
          while let current = raster, current.count > 1, request.playing {
            let deadline = ContinuousClock.now + .seconds(current.delay)
            guard let index = playback.next(after: current) else { return }
            let next = try await loader.load(pixels: request.pixels, frame: index)
            try await Task.sleep(until: deadline, clock: .continuous)
            try Task.checkCancellation()
            if index == 0 { playback.completed += 1 }
            show(next)
          }
        } catch {
          if !Task.isCancelled {
            failed = true
            image = nil
            playback.playing = false
          }
        }
      }
    }
    .task {
      var date = modificationDate
      while !Task.isCancelled {
        do { try await Task.sleep(for: .seconds(1)) } catch { return }
        let current = modificationDate
        if current != date {
          date = current
          raster = nil
          image = nil
          failed = false
          loader = ImageLoader(url)
          playback = Playback()
        }
      }
    }
  }

  private func display(frame: Int, pixels: Int) async throws {
    let next = try await loader.load(pixels: pixels, frame: frame)
    try Task.checkCancellation()
    if raster == nil { playback.playing = next.count > 1 && !reduceMotion }
    show(next)
  }

  private func show(_ next: Raster) {
    raster = next
    image = NSImage(cgImage: next.image, size: next.size)
  }

  private var modificationDate: Date? {
    try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
  }
}

struct Playback {
  var playing = false
  var completed = 0
  var finished = false

  mutating func toggle() {
    playing.toggle()
  }

  mutating func next(after frame: Raster) -> Int? {
    guard playing else { return nil }
    if frame.frame + 1 < frame.count { return frame.frame + 1 }
    if frame.loops > 0 && completed + 1 >= frame.loops {
      playing = false
      finished = true
      return nil
    }
    return 0
  }
}
