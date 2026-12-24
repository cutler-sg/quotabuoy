import SwiftUI

struct Dial: View {
  let provider: String
  let fraction: Double?
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let tint = Account.dialColor(provider, dark: scheme == .dark)
    ZStack {
      Circle().stroke(
        tint.opacity(scheme == .dark ? 0.4 : 0.34),
        style: StrokeStyle(lineWidth: 3, dash: fraction == nil ? [3, 2] : []))
      if let fraction, fraction > 0 {
        Circle().trim(from: 0, to: fraction)
          .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: fraction > 0.9 ? .butt : .round))
          .rotationEffect(
            .degrees(-90))
      }
    }.frame(width: 13, height: 13).padding(1.5)
  }
}

struct DialStrip: View {
  let dials: [ProviderDial]
  let urgent: Bool
  let warning: Bool
  let remaining: Bool
  var body: some View {
    HStack(spacing: 4) {
      ForEach(dials) { dial in
        Dial(provider: dial.id, fraction: dial.peak?.fillFraction(remaining: remaining))
      }
      if urgent || warning || dials.isEmpty {
        Image(
          systemName: urgent
            ? "bell.badge.fill"
            : warning ? "exclamationmark.triangle.fill" : "gauge.with.dots.needle.50percent"
        )
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(urgent || warning ? Color.orange : Color.primary)
      }
    }.padding(.horizontal, 1).frame(height: 18).fixedSize()
  }
}

struct MenuLabel: View {
  @ObservedObject var monitor: Monitor
  private var remaining: Bool { monitor.options.remaining }
  @AppStorage("hiddenProviders") private var hidden = ""
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let snapshot = monitor.snapshot
    let dials = snapshot.menuDials(hidden: hidden, options: monitor.options)
    let urgent = snapshot.accounts.contains {
      $0.usage?.grants?.contains { $0.urgent(.now, lead: monitor.options.lead) } == true
    }
    let warning =
      monitor.visibleCredits.contains { $0.low(monitor.creditSettings) }
      || snapshot.windows.contains { $0.critical(.now) } || snapshot.issue != nil
      || snapshot.accounts.contains { $0.issue != nil || ($0.usage?.balance ?? 20) < 20 }
    let strip = DialStrip(dials: dials, urgent: urgent, warning: warning, remaining: remaining)
    let summary = dials.map { dial in
      (dial.primary.map { snapshot.title($0.account, monitor.options) } ?? dial.title)
        + (dial.pins == nil ? " " : " · " + (dial.peak?.displayName ?? "Pin unavailable") + " ")
        + (dial.peak.map { remaining ? $0.remainingPercent + " remaining" : $0.percent + " used" }
          ?? "no percentage")
        + (dial.stale ? " · check account" : "")
    }
    let notice =
      urgent
      ? "Manual reset expires within \(monitor.options.leadHours) hours"
      : warning ? "Quota or connection warning" : ""
    let label = (["QuotaBuoy"] + summary + [notice]).filter { !$0.isEmpty }.joined(separator: ", ")
    image(strip).renderingMode(.original).accessibilityLabel(Text(label)).help(label)
  }

  // MenuBarExtra needs a single native image to preserve the dial colors and intrinsic width.
  private func image(_ strip: DialStrip) -> Image {
    let renderer = ImageRenderer(content: strip.environment(\.colorScheme, scheme))
    renderer.scale = 2
    guard let image = renderer.nsImage else {
      return Image(systemName: "gauge.with.dots.needle.50percent")
    }
    image.isTemplate = false
    return Image(nsImage: image)
  }
}
