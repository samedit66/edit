import AppKit
import Testing

@testable import edit

extension ProjectTests {
  @Test func byteRowsAndPages() throws {
    defer { cleanup() }
    let bytes = Data([0, 31, 32, 65, 126, 127, 128, 255] + Array(48...55))
    var data = Data(repeating: 0, count: Int(BytePage.size))
    data.replaceSubrange(0..<16, with: bytes)
    data.append(66)
    try data.write(to: file)
    let first = try BytePage(file)
    #expect(first.data.count == Int(BytePage.size))
    let row = first.row(at: 0)
    #expect(row.address == "00000000")
    #expect(row.hex == "00 1F 20 41 7E 7F 80 FF  30 31 32 33 34 35 36 37")
    #expect(row.ascii == ".. A~...01234567")
    #expect(first.row(at: 16).address == "00000010")
    let last = try BytePage(file, offset: BytePage.size)
    #expect(last.row(at: 0).address == "00002000")
    #expect(last.row(at: 0).ascii == "B")
    try Data().write(to: file)
    #expect(try BytePage(file, offset: BytePage.size).data.isEmpty)
  }

  @Test @MainActor func previewAndCancel() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let binary = root.appendingPathComponent("renderer.bin")
    let bytes = Data([0, 255, 65])
    try bytes.write(to: binary)
    let model = Workspace(root: root)
    model.open(file)
    model.editor.insertText("new", replacementRange: NSRange(location: 0, length: 0))
    let caret = model.position
    model.open(binary)
    #expect(try Document(file).text.hasPrefix("new"))
    #expect(model.unsupported == binary)
    #expect(model.raw == nil)
    #expect(!model.canSave)
    #expect(model.path == "renderer.bin")
    model.cancelPreview()
    #expect(model.activeURL == file)
    #expect(model.position == caret)
    #expect(model.canSave)
    model.open(binary)
    model.viewBytes()
    #expect(model.raw?.data == bytes)
    #expect(model.document == nil)
    #expect(model.unsupported == nil)
    #expect(!model.canSave)
    model.save()
    #expect(try Data(contentsOf: binary) == bytes)
    model.closeFile()
    #expect(model.activeURL == nil)
    model.open(file)
    #expect(model.editor.string.hasPrefix("new"))
  }

  @Test @MainActor func cancelOtherProject() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    let model = Workspace(root: root)
    model.open(file)
    let binary = file.deletingLastPathComponent().appendingPathComponent("renderer.bin")
    try Data([1]).write(to: binary)
    try model.start(Target(binary.path))
    #expect(model.unsupported == binary)
    model.cancelPreview()
    #expect(model.root == root)
    #expect(model.activeURL == file)
  }

  @Test @MainActor func unsupportedLaunch() throws {
    defer { cleanup() }
    _ = NSApplication.shared
    for url in [file, root.appendingPathComponent("executable")] {
      let model = Workspace(root: root)
      try Data([255]).write(to: url)
      try model.start(Target(url.path))
      #expect(model.unsupported == url)
      #expect(model.document == nil)
      #expect(model.raw == nil)
      model.viewBytes()
      #expect(model.raw?.data == Data([255]))
    }
  }
}
