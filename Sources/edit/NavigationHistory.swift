import Foundation

struct NavigationLocation: Equatable {
  let url: URL
  let position: Position
  let scroll: CGFloat?

  func matches(_ other: Self) -> Bool {
    url == other.url && position == other.position
  }
}

struct NavigationHistory {
  enum Direction { case back, forward }
  private(set) var back: [NavigationLocation] = []
  private(set) var forward: [NavigationLocation] = []

  mutating func record(_ from: NavigationLocation?, to: NavigationLocation?) {
    guard let from, let to, !from.matches(to) else { return }
    push(from, onto: .back)
    forward.removeAll()
  }

  private mutating func push(_ location: NavigationLocation, onto direction: Direction) {
    let path = direction == .back ? \Self.back : \Self.forward
    if self[keyPath: path].last?.matches(location) == true { self[keyPath: path].removeLast() }
    self[keyPath: path].append(location)
    if self[keyPath: path].count > 100 { self[keyPath: path].removeFirst() }
  }

  mutating func remove(_ url: URL) {
    back.removeAll { $0.url == url }
    forward.removeAll { $0.url == url }
  }

  func next(_ direction: Direction) -> NavigationLocation? {
    direction == .back ? back.last : forward.last
  }

  // Commit only after the destination has opened. A nil origin skips a missing file.
  mutating func consume(_ direction: Direction, from origin: NavigationLocation?) {
    guard next(direction) != nil else { return }
    if direction == .back { back.removeLast() } else { forward.removeLast() }
    if let origin { push(origin, onto: direction == .back ? .forward : .back) }
  }
}
