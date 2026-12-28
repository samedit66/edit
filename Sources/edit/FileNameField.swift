import AppKit
import SwiftUI

struct FileNameField: NSViewRepresentable {
  let url: URL
  let finish: (String?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }

  func makeNSView(context: Context) -> NSTextField {
    let field = NSTextField(string: url.lastPathComponent)
    field.delegate = context.coordinator
    field.lineBreakMode = .byTruncatingMiddle
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    DispatchQueue.main.async {
      field.window?.makeFirstResponder(field)
      let stem = url.deletingPathExtension().lastPathComponent
      field.currentEditor()?.selectedRange = NSRange(location: 0, length: stem.utf16.count)
    }
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {}

  final class Coordinator: NSObject, NSTextFieldDelegate {
    let finish: (String?) -> Void
    init(finish: @escaping (String?) -> Void) { self.finish = finish }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool
    {
      guard command == #selector(NSResponder.cancelOperation(_:)) else { return false }
      finish(nil)
      return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
      let movement = notification.userInfo?["NSTextMovement"] as? Int
      let field = notification.object as? NSTextField
      finish(movement == NSTextMovement.return.rawValue ? field?.stringValue : nil)
    }
  }
}
