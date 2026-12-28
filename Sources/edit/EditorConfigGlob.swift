import Foundation

// Carry a set of possible path offsets through the pattern. Alternatives share
// their suffix, so nested braces and numeric ranges need no eager expansion.
struct EditorConfigGlob {
  private let pattern: [Character]
  private let path: [Character]
  private let starts: Set<Int>

  init(_ glob: String, path relative: String) {
    let anchored = glob.contains("/")
    pattern = Array(glob.dropFirst(glob.first == "/" ? 1 : 0))
    let path =
      !anchored && !glob.contains("**")
      ? Array(relative.split(separator: "/").last ?? "") : Array(relative)
    self.path = path
    starts = anchored ? [0] : Set([0] + path.indices.compactMap { path[$0] == "/" ? $0 + 1 : nil })
  }

  var matches: Bool {
    match(pattern.indices, starts).contains(path.count)
  }

  private typealias Member = (value: Character, escaped: Bool)

  // Follow editorconfig-core-test for ranges, escaped brackets and literal
  // brackets spanning a path separator.
  private func characterClass(_ range: Range<Int>) -> (end: Int, members: [Member])? {
    var members = [Member]()
    var i = range.lowerBound
    while i < range.upperBound {
      if pattern[i] == "]" { return (i, members) }
      let escaped = pattern[i] == "\\" && i + 1 < range.upperBound
      if escaped { i += 1 }
      if pattern[i] == "/" { return nil }
      members.append((pattern[i], escaped))
      i += 1
    }
    return nil
  }

  private func contains(_ members: ArraySlice<Member>, _ c: Character) -> Bool {
    var rest = members
    while let first = rest.popFirst() {
      if rest.count >= 2, let dash = rest.first, dash.value == "-", !dash.escaped {
        rest.removeFirst()
        let last = rest.removeFirst()
        if first.value <= c && c <= last.value { return true }
      } else if c == first.value {
        return true
      }
    }
    return false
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
        guard let group = characterClass(i..<end) else {
          offsets = advance { $0 == "[" }
          continue
        }
        let negative = group.members.first.map { $0.value == "!" && !$0.escaped } ?? false
        let members = group.members.dropFirst(negative ? 1 : 0)
        offsets = advance { $0 != "/" && contains(members, $0) != negative }
        i = group.end + 1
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
              let digits = String(path[p..<j])
              guard let n = Int(digits) else { break }
              if String(n) == digits && (low...high).contains(n) { numbers.insert(j) }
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
        if let group = characterClass(i..<range.upperBound) { i = group.end }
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
