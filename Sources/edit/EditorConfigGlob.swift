import Foundation

// Carry a set of possible path offsets through the pattern. Alternatives share
// their suffix, so nested braces and numeric ranges need no eager expansion.
struct EditorConfigGlob {
  private let pattern: [Character]
  private let path: [Character]

  init(_ glob: String, path relative: String) {
    var inClass = false
    let anchored = glob.contains { c in
      if c == "[" { inClass = true }
      if c == "]" { inClass = false }
      return c == "/" && !inClass
    }
    pattern = Array(glob.dropFirst(glob.first == "/" ? 1 : 0))
    path = Array(anchored ? relative : String(relative.split(separator: "/").last ?? ""))
  }

  var matches: Bool {
    match(pattern.indices, [0]).contains(path.count)
  }

  private func match(_ range: Range<Int>, _ start: Set<Int>) -> Set<Int> {
    var offsets = start
    var i = range.lowerBound
    let end = range.upperBound
    while i < end && !offsets.isEmpty {
      let token = pattern[i]
      i += 1
      func advance(_ test: (Character) -> Bool) -> Set<Int> {
        Set(offsets.compactMap { $0 < path.count && test(path[$0]) ? $0 + 1 : nil })
      }
      switch token {
      case "*":
        let recursive = i < end && pattern[i] == "*"
        if recursive { i += 1 }
        let directories =
          recursive && i < end && pattern[i] == "/"
          && (i == 2 || pattern[i - 3] == "/")
        if directories { i += 1 }
        var reachable = offsets
        for j in offsets.min()!..<path.count where reachable.contains(j) {
          if recursive || path[j] != "/" { reachable.insert(j + 1) }
          if directories && path[j] == "/" { offsets.insert(j + 1) }
        }
        if !directories { offsets = reachable }
      case "?": offsets = advance { $0 != "/" }
      case "[":
        guard let close = pattern[i..<end].firstIndex(of: "]") else {
          offsets = advance { $0 == "[" }
          continue
        }
        let negative = pattern[i] == "!"
        let members = pattern[(negative ? i + 1 : i)..<close]
        offsets = advance { $0 != "/" && members.contains($0) != negative }
        i = close + 1
      case "{":
        guard let parts = alternatives(i..<end), let last = parts.last else {
          offsets = advance { $0 == "{" }
          continue
        }
        if parts.count > 1 {
          var union = Set<Int>()
          for part in parts { union.formUnion(match(part, offsets)) }
          offsets = union
        } else {
          let bounds = String(pattern[last]).components(separatedBy: "..")
          guard bounds.count == 2, let low = Int(bounds[0]), let high = Int(bounds[1]), low < high
          else {
            offsets = advance { $0 == "{" }
            continue
          }
          var numbers = Set<Int>()
          for p in offsets where p < path.count {
            var j = path[p] == "-" ? p + 1 : p
            while j < path.count, path[j].isASCII, path[j].isNumber {
              j += 1
              guard let n = Int(String(path[p..<j])) else { break }
              if (low...high).contains(n) { numbers.insert(j) }
            }
          }
          offsets = numbers
        }
        i = last.upperBound + 1
      case "\\" where i < end:
        offsets = advance { $0 == pattern[i] }
        i += 1
      default: offsets = advance { $0 == token }
      }
    }
    return offsets
  }

  private func alternatives(_ range: Range<Int>) -> [Range<Int>]? {
    var depth = 0
    var result = [Range<Int>]()
    var start = range.lowerBound
    var i = start
    while i < range.upperBound {
      switch pattern[i] {
      case "\\": i += 1
      case "[":
        if let close = pattern[i..<range.upperBound].firstIndex(of: "]") { i = close }
      case "{": depth += 1
      case "}" where depth == 0: return result + [start..<i]
      case "}": depth -= 1
      case "," where depth == 0:
        result.append(start..<i)
        start = i + 1
      default: break
      }
      i += 1
    }
    return nil
  }
}
