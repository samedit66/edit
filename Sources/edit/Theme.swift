import SwiftUI

enum Theme: String, CaseIterable {
  case icy = "Icy"
  case violet = "Violet"

  private func color(_ icy: UInt32, _ violet: UInt32) -> Color {
    let rgb = self == .icy ? icy : violet
    return Color(
      .sRGB, red: Double(rgb >> 16) / 255,
      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
  }

  // Violet uses terminal/Violet.terminal and the btop palette in samedit66/dotfiles.
  var background: Color { color(0x161C24, 0x19171E) }
  var text: Color { color(0xFFFFFF, 0xF1EAFE) }
  var muted: Color { color(0xA1ACB8, 0x91879F) }
  var accent: Color { color(0x8CD6FA, 0xC7A3FF) }
  var cursor: Color { color(0x8CD6FA, 0xD3B4FF) }
  var selection: Color { color(0x365D82, 0x6E24CC) }
  var result: Color { color(0x304658, 0x44345A) }
  var stringLiteral: Color { color(0x9FE5BF, 0xA7E6CA) }
  var error: Color { color(0xFF8181, 0xFF91AD) }
  var warning: Color { color(0xFFB660, 0xFFD39D) }
  var facet: Color { color(0x007AFF, 0x6E24CC) }
}
