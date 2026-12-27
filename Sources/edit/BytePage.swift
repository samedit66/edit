import Foundation

struct BytePage {
  static let size: UInt64 = 8192
  let url: URL
  let offset: UInt64
  let length: UInt64
  let data: Data

  init(_ url: URL, offset: UInt64 = 0) throws {
    guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
      throw CocoaError(.fileReadUnsupportedScheme)
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    self.url = url
    length = try handle.seekToEnd()
    let last = (max(1, length) - 1) / Self.size
    self.offset = min(offset / Self.size, last) * Self.size
    try handle.seek(toOffset: self.offset)
    data = try handle.read(upToCount: Int(Self.size)) ?? Data()
  }

  private static let hex = (0...255).map { String(format: "%02X", $0) }
  var offsetWidth: Int { max(8, String(length, radix: 16).count) }

  func row(at index: Int) -> (address: String, hex: String, ascii: String) {
    let bytes = data[index..<min(index + 16, data.count)]
    let address = String(format: "%0*llX", Int32(offsetWidth), offset + UInt64(index))
    var hex = ""
    var ascii = ""
    for (i, byte) in bytes.enumerated() {
      if i > 0 { hex += i == 8 ? "  " : " " }
      hex += Self.hex[Int(byte)]
      ascii.append((32...126).contains(byte) ? Character(UnicodeScalar(byte)) : ".")
    }
    return (address, hex, ascii)
  }
}
