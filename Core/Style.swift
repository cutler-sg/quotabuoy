import SwiftUI

struct ProviderMark: View {
  @Environment(\.colorScheme) private var scheme
  let provider: String

  static func asset(_ provider: String, dark: Bool) -> String? {
    switch provider {
    case "claude", "codex", "antigravity", "copilot", "meta", "gemini", "vertex", "qwen",
      "iflow", "deepseek", "glm", "minimax", "xiaomi":
      provider
    case "devin", "stepfun": dark ? provider + "-dark" : provider
    case "xai", "grok", "x-ai": dark ? "grok-dark" : "grok"
    case "kimi", "kimi-ai": dark ? "kimi-tile-white" : "kimi-tile-black"
    case "openai", "openai-compatibility": dark ? "openai-dark" : "openai-light"
    case "aistudio", "google-ultra", "gemini-cli", "interactions": "gemini"
    case "anti-gravity": "antigravity"
    case "github-copilot": "copilot"
    case "muse": "meta"
    case "vertexai", "vertex-ai": "vertex"
    default: nil
    }
  }

  var body: some View {
    Group {
      if let name = Self.asset(provider, dark: scheme == .dark),
        let url = Bundle.main.url(forResource: "provider-" + name, withExtension: "png"),
        let image = NSImage(contentsOf: url)
      {
        Image(nsImage: image).renderingMode(.original).resizable().scaledToFit()
      } else {
        ProviderMonogram(provider: provider, tint: Account.dialColor(provider, dark: scheme == .dark))
      }
    }.accessibilityHidden(true)
  }
}

extension Account {
  static func dialColor(_ provider: String, dark: Bool) -> Color {
    switch provider {
    case "claude":
      return dark
        ? Color(red: 1, green: 0.69, blue: 0.51) : Color(red: 0.72, green: 0.28, blue: 0.08)
    case "codex":
      return dark
        ? Color(red: 0.36, green: 0.93, blue: 0.93) : Color(red: 0, green: 0.43, blue: 0.5)
    case "antigravity":
      return dark
        ? Color(red: 0.76, green: 0.68, blue: 1) : Color(red: 0.35, green: 0.2, blue: 0.75)
    case "elevenlabs": return dark ? .mint : Color(red: 0, green: 0.38, blue: 0.29)
    case "openrouter", "openrouter-direct": return dark ? .white : .indigo
    case "xai":
      return dark ? Color(red: 1, green: 0.88, blue: 0.46) : Color(red: 0.55, green: 0.35, blue: 0)
    default:
      return Color(
        hue: Double(provider.utf8.reduce(0) { ($0 * 31 + Int($1)) % 360 }) / 360,
        saturation: dark ? 0.52 : 0.78, brightness: dark ? 1 : 0.62)
    }
  }

}

extension WindowLimit {
  func fillFraction(remaining: Bool) -> Double {
    let fraction = min(1, max(0, used / 100))
    return remaining ? 1 - fraction : fraction
  }

  var percent: String { used.formatted(.number.precision(.fractionLength(0...1))) + "%" }
  var color: Color { used >= 90 ? .critical : used >= 75 ? .warning : .mint }
  // Usage measured before a refill no longer describes the current window.
  func due(_ now: Date) -> Bool { (reset ?? .distantFuture) <= now }
  func critical(_ now: Date) -> Bool { used >= 90 && !due(now) }
  func spoken(_ now: Date, remaining: Bool) -> String {
    (remaining ? remainingPercent + " left" : percent + " used")
      + (reset == nil ? "" : due(now) ? ", reset due" : ", resets in " + countdown(now))
  }
  func countdown(_ now: Date) -> String {
    guard let reset else { return "" }
    let delta = reset.timeIntervalSince(now)
    if delta <= 0 { return "Reset due" }
    if delta < 60 { return "<1m" }
    let units: Set<Duration.UnitsFormatStyle.Unit> =
      delta >= 86400 ? [.days, .hours] : [.hours, .minutes]
    return Duration.seconds(delta).formatted(
      .units(allowed: units, width: .narrow))
  }
}

struct Meter: View {
  private func fillWidth(_ width: CGFloat) -> CGFloat {
    let value = limit.fillFraction(remaining: remaining)
    return value > 0 ? max(2, width * value) : 0
  }
  let limit: WindowLimit
  var remaining = false
  var tint: Color?
  var marker: Double?
  var body: some View {
    GeometryReader { frame in
      Capsule().fill(tint == nil ? Color.secondary.opacity(0.20) : Color.primary.opacity(0.16))
        .overlay(alignment: .leading) {
          Capsule().fill(tint ?? limit.color).frame(
            width: fillWidth(frame.size.width))
        }
      if let marker {
        Capsule().fill(Color.primary).frame(width: 2, height: 11)
          .shadow(color: .black.opacity(0.5), radius: 1)
          .position(x: marker * frame.size.width, y: 2.5)
      }
    }.frame(height: 5).accessibilityHidden(true)
  }
}
