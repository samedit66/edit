import Foundation

public struct SyntaxSpan: Sendable, Equatable {
  public enum Kind: Sendable, Equatable {
    case heading, strong, emphasis, link, marker, code
    case keyword, identifier, function, atom, punctuation, string, number, comment
    case literal, key, constant
    case addition, deletion
    case embedded(String)
  }

  /// UTF-16 offsets into the exact source snapshot, including line endings.
  public let range: NSRange
  public let kind: Kind

  public init(_ range: NSRange, _ kind: Kind) {
    self.range = range
    self.kind = kind
  }
}

public protocol SyntaxProvider: Sendable {
  var id: String { get }
  func spans(in source: String) -> [SyntaxSpan]
}
