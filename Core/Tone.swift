import SwiftUI

// System orange and red fall below 4.5:1 as text on light surfaces, so light mode uses deeper shades.
extension ShapeStyle where Self == Color {
  static var warning: Color { .tone(light: 0x9e4205, dark: 0xff9f0a) }
  static var critical: Color { .tone(light: 0xc2181e, dark: 0xff6b63) }
}

extension Color {
  fileprivate static func tone(light: Int, dark: Int) -> Color {
    #if os(macOS)
      Color(
        nsColor: NSColor(name: nil) {
          NSColor(Color(code: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    #elseif os(iOS)
      Color(uiColor: UIColor { UIColor(Color(code: $0.userInterfaceStyle == .dark ? dark : light)) })
    #else
      Color(code: dark)
    #endif
  }

  private init(code: Int) {
    self.init(
      red: Double(code >> 16) / 255, green: Double((code >> 8) & 255) / 255,
      blue: Double(code & 255) / 255)
  }
}
