import Foundation

enum SymbolIcon: String {
  case function
  case type = "cube"
  case module = "shippingbox"
  case file = "doc"
  case folder
  case field = "circle.fill"
  case keyword = "chevron.left.forwardslash.chevron.right"
  case snippet = "text.badge.plus"
  init(completion: Int?) {
    switch completion {
    case 2, 3, 4: self = .function
    case 7, 8, 13, 22, 25: self = .type
    case 9: self = .module
    case 14: self = .keyword
    case 15: self = .snippet
    case 17: self = .file
    case 19: self = .folder
    default: self = .field
    }
  }

  init(symbol: Int) {
    switch symbol {
    case 1: self = .file
    case 2, 3, 4: self = .module
    case 5, 10, 11, 23, 26: self = .type
    case 6, 9, 12, 25: self = .function
    default: self = .field
    }
  }
}

struct NameMatch {
  let rank: Int
  let ranges: [NSRange]
  init?(_ value: String, _ query: String) {
    if query.isEmpty {
      rank = 0
      ranges = []
      return
    }
    let exact = value.hasPrefix(query)
    let contiguous = (value as NSString).range(of: query, options: .caseInsensitive)
    if contiguous.location != NSNotFound {
      rank = exact ? (value == query ? 0 : 1) : (contiguous.location == 0 ? 2 : 3)
      ranges = [contiguous]
      return
    }
    var rest = query[...]
    var spans: [NSRange] = []
    for index in value.indices {
      guard let first = rest.first else { break }
      if value[index].lowercased() == first.lowercased() {
        spans.append(NSRange(index..<value.index(after: index), in: value))
        rest.removeFirst()
      }
    }
    guard rest.isEmpty else { return nil }
    rank = 4
    ranges = spans
  }
}
