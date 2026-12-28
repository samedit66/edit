import Foundation
import ImageIO

struct Raster: Sendable {
  let image: CGImage
  let size: CGSize
  let format: String
  let bytes: Int64
  let frame: Int
  let count: Int
  let delay: Double
  let loops: Int

  var resolution: Int { max(image.width, image.height) }
  var fullSize: Int { Int(max(size.width, size.height)) }
}

// Keep one source per open file. Decode frames on demand, including after a resize.
actor ImageLoader {
  private var source: CGImageSource?
  private var bytes: Int64 = 0
  private var loops: Int?
  private let url: URL

  init(_ url: URL) { self.url = url }

  static let formats = [
    "public.png": "PNG", "public.jpeg": "JPEG", "org.webmproject.webp": "WebP",
    "public.avif": "AVIF", "public.avis": "AVIF", "com.compuserve.gif": "GIF",
    "public.heic": "HEIC", "public.heif": "HEIF", "com.microsoft.bmp": "BMP",
    "public.tiff": "TIFF", "com.microsoft.ico": "ICO", "com.apple.icns": "ICNS",
  ]

  func load(pixels: Int, frame: Int = 0) throws -> Raster {
    try Task.checkCancellation()
    if source == nil {
      let info = try url.resourceValues(forKeys: [.fileSizeKey])
      bytes = Int64(info.fileSize ?? 0)
      source = CGImageSourceCreateWithURL(url as CFURL, nil)
    }
    guard let source,
      let type = CGImageSourceGetType(source) as String?, let format = Self.formats[type],
      CGImageSourceGetCount(source) > 0
    else { throw CocoaError(.fileReadCorruptFile) }

    func dimensions(_ index: Int) -> CGSize {
      let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as NSDictionary?
      let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
      let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
      let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
      return orientation >= 5
        ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }

    let dictionary: CFString? =
      switch format {
      case "GIF": kCGImagePropertyGIFDictionary
      case "PNG": kCGImagePropertyPNGDictionary
      case "WebP": kCGImagePropertyWebPDictionary
      default: nil
      }
    let count = dictionary == nil ? 1 : CGImageSourceGetCount(source)
    guard (0..<count).contains(frame) else { throw CocoaError(.fileReadCorruptFile) }
    var delay = 0.1
    if count > 1, let dictionary {
      let properties = CGImageSourceCopyPropertiesAtIndex(source, frame, nil) as NSDictionary?
      let timing = properties?[dictionary] as? NSDictionary
      let seconds = (timing?["UnclampedDelayTime"] ?? timing?["DelayTime"]) as? Double ?? 0.1
      delay = seconds > 0 ? max(0.01, seconds) : 0.1
      if loops == nil {
        let container = CGImageSourceCopyProperties(source, nil) as NSDictionary?
        loops = (container?[dictionary] as? NSDictionary)?["LoopCount"] as? Int ?? 1
      }
    }
    var index = frame
    if format == "HEIF" || format == "HEIC" || format == "AVIF" {
      index = CGImageSourceGetPrimaryImageIndex(source)
    } else if format == "ICO" || format == "ICNS" {
      var largest: CGFloat = 0
      for candidate in 0..<CGImageSourceGetCount(source) {
        let size = dimensions(candidate)
        if size.width * size.height > largest {
          largest = size.width * size.height
          index = candidate
        }
      }
    }
    let size = dimensions(index)
    guard size.width > 0, size.height > 0 else { throw CocoaError(.fileReadCorruptFile) }
    try Task.checkCancellation()
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: max(1, pixels),
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    else { throw CocoaError(.fileReadCorruptFile) }
    return Raster(
      image: image, size: size, format: format == "PNG" && count > 1 ? "APNG" : format,
      bytes: bytes, frame: frame, count: count, delay: delay, loops: loops ?? 1)
  }
}
