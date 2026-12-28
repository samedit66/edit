import SwiftUI

enum Theme: String, CaseIterable {
  case icy = "Icy"
  case violet = "Violet"
  case monochromator = "Monochromator"

  private func color(_ icy: UInt32, _ violet: UInt32, _ monochromator: UInt32) -> Color {
    let rgb =
      switch self {
      case .icy: icy
      case .violet: violet
      case .monochromator: monochromator
      }
    return Color(
      .sRGB, red: Double(rgb >> 16) / 255,
      green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
  }

  var background: Color { color(0x141D26, 0x1C1923, 0x0B0B0E) }
  var panel: Color { color(0x1B2733, 0x26222F, 0x141417) }
  var border: Color { color(0x314251, 0x40384D, 0x2B2B30) }
  var result: Color { color(0x253E50, 0x393049, 0x27272D) }
  var selection: Color { color(0x39566C, 0x514069, 0x393940) }
  var text: Color { color(0xD1DEE8, 0xDCD5E6, 0xCACACF) }
  var muted: Color { color(0x879EAF, 0xA095B2, 0x8C8C96) }
  var accent: Color { color(0x8DCAEB, 0xC2A6EF, 0xE4E4E8) }
  var cursor: Color { accent }
  var prominent: Color { color(0xE5F1FC, 0xF1E8FA, 0xF6F6F7) }
  var keyword: Color { color(0xB5CCF2, 0xE3B4D3, 0xF2F2F4) }
  var atom: Color { color(0x89D8CC, 0xB9B6F4, 0x65E68A) }
  var number: Color { color(0xB7DCA9, 0xEAC7A2, 0xDADADF) }
  var stringLiteral: Color { self == .monochromator ? atom : number }
  var error: Color { color(0xFF9289, 0xFF929D, 0xFF898E) }
  var warning: Color { color(0xE9C182, 0xECCA84, 0xE6C17C) }
}
