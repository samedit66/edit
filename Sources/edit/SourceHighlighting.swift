import AppKit
import PluginAPI

extension ExtensionRegistry {
  func highlights(for source: String, using syntax: any SyntaxProvider) -> [SyntaxSpan] {
    let text = source as NSString
    var result: [SyntaxSpan] = []
    for span in syntax.spans(in: source) {
      if Task.isCancelled { return [] }
      guard span.range.fits(text.length) else { continue }
      guard case .embedded(let language) = span.kind else {
        result.append(span)
        continue
      }
      guard let provider = embeddedSyntax[language], provider.id != syntax.id else {
        result.append(SyntaxSpan(span.range, .code))
        continue
      }
      // Only expand one level. A language plugin cannot recursively invoke another.
      for token in provider.spans(in: text.substring(with: span.range))
      where token.range.fits(span.range.length) {
        let range = NSRange(
          location: span.range.location + token.range.location, length: token.range.length)
        result.append(SyntaxSpan(range, token.kind))
      }
    }
    return result
  }
}

extension NSRange {
  fileprivate func fits(_ count: Int) -> Bool {
    location >= 0 && location <= count && length > 0 && length <= count - location
  }
}

@MainActor
final class SourceHighlighting {
  private var job: Task<Void, Never>?
  private var spans: [SyntaxSpan] = []
  private var theme: Theme = .icy
  private var size = Typography.standard
  private var active = false

  func update(
    _ editor: TextEditor, syntax: (any SyntaxProvider)?, registry: ExtensionRegistry, typing: Bool
  ) {
    job?.cancel()
    job = nil
    spans = []
    let wasActive = active
    active = syntax != nil
    guard let syntax else {
      if wasActive { render(editor) }
      return
    }
    let source = editor.string
    job = Task.detached(priority: .userInitiated) { [weak self, weak editor] in
      if typing {
        do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
      }
      guard !Task.isCancelled else { return }
      let spans = registry.highlights(for: source, using: syntax)
      await MainActor.run { [weak self, weak editor] in
        guard !Task.isCancelled, let self, let editor, !editor.hasMarkedText() else { return }
        self.spans = spans
        self.render(editor)
      }
    }
  }

  func restyle(_ editor: TextEditor, theme: Theme? = nil, size: Int? = nil) {
    if let theme { self.theme = theme }
    if let size { self.size = size }
    if active { render(editor) }
  }

  private func render(_ editor: TextEditor) {
    guard let storage = editor.textStorage, !editor.hasMarkedText() else { return }
    let normal = Typography.font(size)
    let bold =
      NSFont(name: "FiraCode-Bold", size: CGFloat(size))
      ?? NSFontManager.shared.convert(normal, toHaveTrait: .boldFontMask)
    let base: [NSAttributedString.Key: Any] = [
      .font: normal, .foregroundColor: NSColor(theme.text),
    ]
    let full = NSRange(location: 0, length: storage.length)
    storage.beginEditing()
    storage.removeAttribute(.obliqueness, range: full)
    storage.removeAttribute(.underlineStyle, range: full)
    storage.addAttributes(base, range: full)
    for span in spans where span.range.fits(storage.length) {
      var style: [NSAttributedString.Key: Any] = [:]
      switch span.kind {
      case .heading:
        style[.font] = bold
        style[.foregroundColor] = NSColor(theme.accent)
      case .literal where theme == .monochromator:
        style[.foregroundColor] = NSColor(theme.atom)
      case .keyword, .literal:
        style[.font] = bold
        style[.foregroundColor] = NSColor(theme.keyword)
      case .function:
        style[.foregroundColor] = NSColor(theme.prominent)
        style[.obliqueness] = 0.18
        if theme == .monochromator { style[.font] = bold }
      case .atom: style[.foregroundColor] = NSColor(theme.atom)
      case .strong: style[.font] = bold
      case .emphasis: style[.obliqueness] = 0.18
      case .key, .constant:
        style[.foregroundColor] = NSColor(theme == .monochromator ? theme.atom : theme.prominent)
      case .identifier: style[.foregroundColor] = NSColor(theme.prominent)
      case .marker: style[.foregroundColor] = NSColor(theme.accent)
      case .link:
        style[.foregroundColor] = NSColor(theme.accent)
        style[.underlineStyle] = NSUnderlineStyle.single.rawValue
      case .number, .code: style[.foregroundColor] = NSColor(theme.number)
      case .comment, .punctuation: style[.foregroundColor] = NSColor(theme.muted)
      case .deletion: style[.foregroundColor] = NSColor(theme.error)
      case .addition: style[.foregroundColor] = NSColor(theme.atom)
      case .string: style[.foregroundColor] = NSColor(theme.stringLiteral)
      case .embedded: continue
      }
      storage.addAttributes(style, range: span.range)
    }
    storage.endEditing()
    var typing = editor.typingAttributes
    typing.removeValue(forKey: .obliqueness)
    typing.removeValue(forKey: .underlineStyle)
    typing.merge(base) { _, value in value }
    editor.typingAttributes = typing
  }
}
