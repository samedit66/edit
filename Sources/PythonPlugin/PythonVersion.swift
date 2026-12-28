import Foundation
import PluginAPI

// Only compare versions that are visible without executing an interpreter.
private func knownVersion(_ path: String) -> String? {
  let url = URL(fileURLWithPath: path)
  if let text = url.deletingLastPathComponent().deletingLastPathComponent().smallText("pyvenv.cfg"),
    let match = text.firstMatch(of: /(?:^|\n)version(?:_info)?\s*=\s*(\d+\.\d+(?:\.\d+)?)/)
  {
    return String(match.1)
  }
  for part in url.resolvingSymlinksInPath().pathComponents.reversed() {
    if let value = part.wholeMatch(of: /(?:cpython-)?(\d+\.\d+(?:\.\d+)?)(?:-.*)?/) {
      return String(value.1)
    }
  }
  return nil
}

extension ToolContext {
  mutating func choosePython(_ candidates: [String], pin: String?) {
    let package = pins["root"] == nil ? detected?.package ?? root : root
    let config = package.smallText("pyproject.toml") ?? ""
    let requirement = config.firstMatch(of: /(?:^|\n)\s*requires-python\s*=\s*["']([^"']+)["']/).map
    { String($0.1) }
    let constraints =
      requirement?.split(separator: ",").compactMap { item in
        item.trimmingCharacters(in: .whitespaces).wholeMatch(
          of: /(>=|<=|==|!=|>|<)(\d+\.\d+(?:\.\d+)?)/
        ).map { (String($0.1), String($0.2)) }
      } ?? []
    func compatible(_ version: String) -> Bool {
      constraints.allSatisfy { op, value in
        let a = version.split(separator: ".").compactMap { Int($0) }
        let b = value.split(separator: ".").compactMap { Int($0) }
        let x = a.count == 2 ? a + [0] : a
        let y = b.count == 2 ? b + [0] : b
        switch op {
        case ">=": return !x.lexicographicallyPrecedes(y)
        case ">": return y.lexicographicallyPrecedes(x)
        case "<": return x.lexicographicallyPrecedes(y)
        case "<=": return !y.lexicographicallyPrecedes(x)
        case "!=": return x != y
        default: return x == y
        }
      }
    }
    var rejected = Set<String>()
    if let requirement {
      notes.append("Requires Python " + String(requirement.prefix(64)))
      if constraints.count == requirement.split(separator: ",").count {
        for path in Set(candidates) {
          if let version = knownVersion(path), !compatible(version) { rejected.insert(path) }
        }
      } else {
        notes.append("Version constraint not verified")
      }
    }
    let available = candidates.filter {
      !rejected.contains($0) && $0 != "/usr/bin/python3"
    }
    select("python", from: available + candidates, pin: pin)
    if pin == nil { paths["python"] = available.first }
    if let selected = paths["python"] {
      if rejected.contains(selected) {
        notes.append("Selected Python conflicts with requires-python")
      }
      if selected == "/usr/bin/python3" {
        notes.append("Xcode Python may lack site-packages for ty")
      }
    } else if !rejected.isEmpty {
      notes.append("No compatible Python detected")
    }
    if let first = candidates.first, rejected.contains(first) {
      notes.append("Skipped incompatible Python · " + first)
    }
  }
}
