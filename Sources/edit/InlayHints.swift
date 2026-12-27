import AppKit
import LanguageServer

enum HintSetting: String, CaseIterable {
  case enabled = "Show Inlay Hints"
  case types = "Type Hints"
  case parameters = "Parameter Hints"

  var key: String {
    switch self {
    case .enabled: "hints"
    case .types: "types"
    case .parameters: "parameters"
    }
  }
}

struct PositionedHint {
  let offset: Int
  let hint: InlayHint
}

@MainActor final class InlayHints {
  private(set) var items = [PositionedHint]()
  private(set) var window: NSRange?
  func clear(_ editor: TextEditor) {
    items.removeAll()
    window = nil
  }
  func set(_ hints: [InlayHint], index: LineIndex, window: NSRange, editor: TextEditor) {
    let source = editor.string
    clear(editor)
    self.window = window
    items = hints.compactMap { hint in
      guard let offset = index.offset(hint.position), offset >= window.location,
        offset <= NSMaxRange(window),
        Range(NSRange(location: offset, length: 0), in: source) != nil
      else { return nil }
      return PositionedHint(offset: offset, hint: hint)
    }.sorted { $0.offset < $1.offset }
  }
}
