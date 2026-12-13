import SwiftUI

struct ResetTimeline: View {
  @ObservedObject var monitor: Monitor
  let now: Date
  let close: () -> Void
  let select: (ResetEvent) -> Void
  @Environment(\.openSettings) private var openSettings
  var body: some View {
    let snapshot = monitor.snapshot
    let events = snapshot.events(at: now)
    let height = min(510, max(220, (NSScreen.main?.visibleFrame.height ?? 800) - 190))
    VStack(spacing: 0) {
      HStack {
        Button(action: close) { Label("All providers", systemImage: "chevron.left") }
          .keyboardShortcut(.leftArrow, modifiers: .command)
        Spacer()
        Text("Resets").font(.headline)
      }.padding(14)
      Divider()
      if let next = events.first(where: { $0.grant != nil }) {
        Button {
          select(next)
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            Label("Next manual reset expiry", systemImage: "bell").foregroundStyle(.orange).font(
              .callout)
            Text(
              next.account.title + " · " + next.date.formatted(.relative(presentation: .numeric))
            ).font(.title3.weight(.semibold))
            Text(next.grant?.label ?? "Manual reset").font(.caption).foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity, alignment: .leading).padding(15).background(
            .primary.opacity(0.05))
        }
      }
      let rows = VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(events.enumerated()), id: \.offset) { _, event in
          Button {
            select(event)
          } label: {
            HStack(spacing: 9) {
              ProviderMark(provider: event.account.provider).frame(width: 18, height: 18)
              VStack(alignment: .leading, spacing: 2) {
                let repeated =
                  snapshot.accounts.filter { $0.provider == event.account.provider }.count > 1
                Text(event.account.title + (repeated ? " " + event.account.shortID : ""))
                  .fontWeight(.medium)
                if let grant = event.grant {
                  Text("\(grant.count)× credit expires" + (grant.paused ? " · paused" : ""))
                    .foregroundStyle(.orange).font(.caption)
                } else if let limit = event.window {
                  Text(limit.displayName + " refill").font(.caption).foregroundStyle(.secondary)
                }
                if !event.account.fresh(now, monitor.options) {
                  Text("Cached").font(.caption).foregroundStyle(.orange)
                }
              }
              Spacer()
              Text(event.date.formatted(.dateTime.day().month(.abbreviated).hour().minute())).font(
                .caption
              ).monospacedDigit()
              Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.padding(.vertical, 9).contentShape(Rectangle())
          }
          Divider()
        }
        ForEach(snapshot.accounts.filter { $0.usage?.grantIssue != nil }) { account in
          Text(account.title + " · Reset details unavailable").font(.caption).padding(.top, 8)
        }
        Text(
          events.isEmpty
            ? "No upcoming times reported" : "Only known times are shown, in local time."
        ).foregroundStyle(.secondary).font(.caption).padding(.vertical, 10)
      }.padding(.horizontal, 16)
      ViewThatFits(in: .vertical) {
        rows.fixedSize(horizontal: false, vertical: true)
        ScrollView { rows }.frame(height: height)
      }.frame(maxHeight: height)
      Divider()
      Button {
        monitor.settingsTab = .pace
        NSApp.activate()
        openSettings()
      } label: {
        HStack {
          Label(
            monitor.options.reminders
              ? "Expiry alert · \(monitor.options.leadHours)h before" : "Expiry alerts off",
            systemImage: "bell")
          Spacer()
          Image(systemName: "gearshape")
        }.padding(13)
      }.font(.callout)
    }.buttonStyle(.plain).frame(width: 382).fixedSize()
  }
}
