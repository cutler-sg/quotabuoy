import SwiftUI

struct ProviderMonogram: View {
  let provider: String
  let tint: Color
  var mono = false

  static func letters(_ provider: String) -> String {
    switch provider.lowercased() {
    case "claude": "C"
    case "codex": "CX"
    case "antigravity", "anti-gravity": "AG"
    case "xai", "grok", "x-ai": "X"
    case "kimi", "kimi-ai": "K"
    case "devin": "D"
    case "copilot", "github-copilot": "CP"
    case "meta", "muse": "M"
    case "gemini", "aistudio", "google-ultra", "gemini-cli", "interactions": "G"
    case "openai", "openai-compatibility": "OA"
    case "vertex", "vertexai", "vertex-ai": "V"
    case "qwen": "Q"
    case "iflow": "IF"
    case "deepseek": "DS"
    case "glm": "GL"
    case "minimax": "MM"
    case "xiaomi": "XM"
    case "stepfun": "SF"
    case "openrouter", "openrouter-direct": "OR"
    case "elevenlabs": "EL"
    case "unknown", "other", "": "?"
    default: String(provider.prefix(2)).uppercased()
    }
  }

  var body: some View {
    GeometryReader { frame in
      let d = min(frame.size.width, frame.size.height)
      let letters = Self.letters(provider)
      let tile = RoundedRectangle(cornerRadius: d * 0.32, style: .continuous)
      ZStack {
        if !mono {
          tile.fill(tint.opacity(0.16))
          tile.strokeBorder(tint.opacity(0.32), lineWidth: d * 0.042)
        }
        Text(letters)
          .font(.system(size: d * (letters.count == 1 ? 0.71 : 0.53), weight: .heavy, design: .rounded))
          .tracking(-d * 0.025).lineLimit(1).minimumScaleFactor(0.6)
          .frame(width: d * 0.91).foregroundStyle(tint)
      }.frame(width: d, height: d).frame(maxWidth: .infinity, maxHeight: .infinity)
    }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
  }
}
