import Foundation

package struct DiagnosticOptions: Decodable, Sendable {
  package let identifier: String?
  package let interFileDependencies: Bool?
  package let workspaceDiagnostics: Bool?
}
package struct SemanticOptions: Decodable, Sendable {
  package struct Legend: Decodable, Sendable {
    package let tokenTypes: [String]
    package let tokenModifiers: [String]
  }
  package let legend: Legend
  package let range: Bool
  package let full: Bool
  package let delta: Bool
  enum Keys: CodingKey { case legend, range, full, delta }
  package init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    legend = try c.decode(Legend.self, forKey: .legend)
    range = (try? c.decode(ProviderSupport.self, forKey: .range))?.enabled == true
    full = (try? c.decode(ProviderSupport.self, forKey: .full))?.enabled == true
    delta =
      (try? c.nestedContainer(keyedBy: Keys.self, forKey: .full).decode(Bool.self, forKey: .delta))
      == true
  }
}
