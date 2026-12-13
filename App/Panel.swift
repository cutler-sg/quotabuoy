import SwiftUI

struct Panel: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var monitor: Monitor
  let now: Date
  @State var provider: String?
  @State private var expanded: Set<String> = []
  @State var timeline = false
  @State var target: QuotaTarget?
  private var remaining: Bool { monitor.options.remaining }
  private var accounts: [Account] {
    monitor.snapshot.accounts.sorted { $0.displayOrder < $1.displayOrder }
  }

  var body: some View {
    Group {
      if timeline {
        ResetTimeline(monitor: monitor, now: now, close: { timeline = false }) { event in
          timeline = false
          provider = event.account.provider
          target = QuotaTarget(account: event.account.id, label: event.window?.label ?? "")
          if event.grant != nil { expanded.insert(event.account.id) }
        }
      } else if provider != nil {
        detail
      } else {
        Overview(
          monitor: monitor, now: now, remaining: $monitor.options.remaining,
          select: {
            provider = $0
            target = $1
          }, resets: { timeline = true })
      }
    }.background(
      scheme == .dark
        ? Color(red: 0.14, green: 0.12, blue: 0.22).opacity(0.94)
        : Color(red: 0.97, green: 0.97, blue: 1).opacity(0.94))
  }

  private var detail: some View {
    let snapshot = monitor.snapshot
    let height = max(260, min(620, (NSScreen.main?.visibleFrame.height ?? 800) - 165))
    return VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button {
          provider = nil
          target = nil
        } label: {
          Label("All providers", systemImage: "chevron.left")
        }.buttonStyle(.plain).keyboardShortcut(.leftArrow, modifiers: .command)
        Spacer()
        Group {
          if monitor.busy {
            Text("Refreshing…")
          } else if let date = snapshot.checked {
            Text("Checked " + date.formatted(date: .omitted, time: .shortened))
          }
        }.font(.callout).foregroundStyle(.primary.opacity(0.75))
        Button(action: monitor.refresh) {
          Image(systemName: "arrow.clockwise").frame(width: 22, height: 22)
        }.buttonStyle(.plain).help("Refresh (⌘R)").accessibilityLabel("Refresh").keyboardShortcut(
          "r"
        )
        .disabled(monitor.busy || (snapshot.retry ?? .distantPast) > now)
      }.padding(.horizontal, 16).padding(.vertical, 9)
      Divider()
      if let message = snapshot.issue {
        Label(message, systemImage: "exclamationmark.triangle").padding(10)
      }
      if accounts.isEmpty
        || (provider != nil && !accounts.contains { $0.provider == provider })
      {
        Label(
          monitor.busy ? "Checking accounts…" : "No enabled accounts",
          systemImage: "person.crop.circle"
        ).padding(24)
      } else {
        ViewThatFits(in: .vertical) {
          list.fixedSize(horizontal: false, vertical: true)
          ScrollView { list }.frame(height: height)
        }.frame(maxHeight: height)
      }
      Divider()
      HStack(spacing: 8) {
        HStack(spacing: 0) {
          ForEach([false, true], id: \.self) { left in
            Button {
              monitor.options.remaining = left
            } label: {
              Text(left ? "Remaining" : "Used").fontWeight(
                remaining == left ? .semibold : .regular
              )
              .frame(width: left ? 78 : 45, height: 21).contentShape(Rectangle())
              .background(
                RoundedRectangle(cornerRadius: 5).fill(
                  Color.primary.opacity(remaining == left ? 0.15 : 0)))
            }.buttonStyle(.plain).accessibilityAddTraits(remaining == left ? .isSelected : [])
              .help(left ? "Show quota remaining" : "Show quota used")
          }
        }.padding(2).background(
          RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
        Label("Select a limit to chart", systemImage: "chart.xyaxis.line").font(.caption)
        Spacer()
        Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).keyboardShortcut("q").help(
          "Quit QuotaBuoy (⌘Q)")
      }.font(.callout).padding(.horizontal, 16).padding(.vertical, 9)
    }.frame(width: 382).fixedSize(horizontal: true, vertical: true)
  }

  private var list: some View {
    let rows = accounts.filter { provider == nil || $0.provider == provider }.sorted {
      $0.id == target?.account && $1.id != target?.account
    }
    return VStack(spacing: 0) {
      ForEach(rows) { account in
        if account.id != rows.first?.id { Divider().padding(.horizontal, 16) }
        AccountView(
          account: account, now: now, remaining: remaining,
          multiple: rows.filter { $0.provider == account.provider }.count > 1,
          expanded: $expanded, demo: monitor.demo, options: monitor.options,
          selectedLabel: account.id == target?.account ? target?.label : nil
        )
      }
    }
  }
}

private struct AccountView: View {
  @Environment(\.colorScheme) private var scheme
  let account: Account
  let now: Date
  let remaining: Bool
  let multiple: Bool
  @Binding var expanded: Set<String>
  let demo: Bool
  let options: DisplayOptions
  @State var selectedLabel: String?

  var link: URL? {
    switch account.provider {
    case "claude": URL(string: "https://claude.ai/settings/usage")
    case "codex": URL(string: "https://chatgpt.com/codex/settings/usage")
    case "openrouter-direct": URL(string: "https://openrouter.ai/settings/credits")
    default: nil
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 7) {
        ProviderMark(provider: account.provider).frame(width: 20, height: 20)
        Text(account.title).font(.headline)
        if multiple { Text("#" + account.id.prefix(4).uppercased()).font(.caption.monospaced()) }
        if let plan = account.usage?.plan {
          Text(plan).font(.callout).foregroundStyle(.primary.opacity(0.72))
        }
        Spacer()
        if let balance = account.usage?.balance {
          Text(dollars(balance)).bold().foregroundStyle(balance < 20 ? Color.red : .primary)
        }
        if let link {
          Button {
            NSWorkspace.shared.open(link)
          } label: {
            Image(systemName: "arrow.up.right").font(.callout.weight(.medium)).frame(
              width: 20, height: 20)
          }.buttonStyle(.plain).help("Open \(account.title) usage").accessibilityLabel(
            "Open \(account.title) usage")
        }
      }.frame(minHeight: 20).padding(.bottom, 2)
      if let issue = account.issue {
        let stale =
          account.fetched.map { " · cached " + $0.formatted(.relative(presentation: .numeric)) }
          ?? ""
        Label(issue + stale, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(
          .orange)
      }
      if let usage = account.usage {
        let chart = usage.chartWindow(selected: selectedLabel)
        ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, limit in
          LimitRow(
            limit: limit, tint: Account.dialColor(account.provider, dark: scheme == .dark),
            now: now, remaining: remaining, selected: chart?.label == limit.label,
            marker: account.fresh(now, options) ? limit.marker(at: now, options: options) : nil
          ) { selectedLabel = limit.label }
        }
        if let chart {
          Burndown(account: account, limit: chart, demo: demo, now: now, options: options)
            .id(chart.label).padding(.top, 5)
        }
        if let issue = usage.grantIssue {
          Label(issue, systemImage: "exclamationmark.circle").font(.callout)
        }
        let active = usage.activeGrants(at: now)
        if let first = active.first {
          let open = expanded.contains(account.id)
          let total = active.reduce(0) { $0 + $1.count }
          Button {
            if open { expanded.remove(account.id) } else { expanded.insert(account.id) }
          } label: {
            HStack(spacing: 6) {
              Image(
                systemName: first.urgent(now, lead: options.lead)
                  ? "bell.badge.fill" : "arrow.counterclockwise.circle")
              Text("\(total) manual reset\(total == 1 ? "" : "s")").fontWeight(.medium)
              Spacer()
              if let expiry = first.expires {
                Text(
                  first.urgent(now, lead: options.lead)
                    ? "Next expiry " + expiry.formatted(.relative(presentation: .numeric))
                    : "Next expiry " + expiry.formatted(.dateTime.day().month(.abbreviated).year()))
              } else {
                Text("Expiry unknown")
              }
              Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption2.bold())
            }.font(.callout).foregroundStyle(
              first.urgent(now, lead: options.lead) ? Color.orange : .primary.opacity(0.85)
            )
            .frame(minHeight: 23).contentShape(Rectangle())
          }.buttonStyle(.plain).help("Manual reset details")
          if open {
            ForEach(Array(active.enumerated()), id: \.offset) { _, grant in
              VStack(alignment: .leading, spacing: 3) {
                Text("\(grant.count)× " + grant.label + (grant.paused ? " (paused)" : ""))
                  .fixedSize(horizontal: false, vertical: true)
                if let expiry = grant.expires {
                  Text(expiry.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(
                    .secondary)
                }
              }.font(.callout).padding(.leading, 19).padding(.vertical, 4)
            }
          }
        }
        if let summary = usage.resetSummary, usage.grants == nil || usage.grants?.isEmpty == true {
          Text(summary).font(.callout).foregroundStyle(.primary.opacity(0.8))
        } else if let ready = usage.applicableResets, ready > 0, !active.isEmpty {
          Text("\(ready.formatted()) usable now").font(.callout).foregroundStyle(
            .primary.opacity(0.8))
        }
        if !usage.notes.isEmpty {
          Text(usage.notes.joined(separator: "  ·  ")).font(.callout).foregroundStyle(
            .primary.opacity(0.76)
          ).fixedSize(horizontal: false, vertical: true).padding(.vertical, 2)
        }
      }
    }.padding(.horizontal, 16).padding(.vertical, 11)
  }
}

private struct LimitRow: View {
  let limit: WindowLimit
  let tint: Color
  let now: Date
  let remaining: Bool
  let selected: Bool
  let marker: Double?
  let action: () -> Void
  @State private var hover = false

  var body: some View {
    Button(action: action) { content }
      .buttonStyle(.plain).onHover { hover = $0 }
      .accessibilityLabel(Text(accessibleName))
      .accessibilityHint("Show remaining quota history").accessibilityAddTraits(
        selected ? .isSelected : []
      )
      .help(Text(tooltip))
  }
  var value: String { remaining ? limit.remainingPercent : limit.percent }
  var accessibleName: String {
    let reset = limit.reset == nil ? "" : ", resets in " + limit.countdown(now)
    return limit.displayName + ", " + value + (remaining ? " left" : " used") + reset
      + markerDescription
  }
  var markerDescription: String {
    guard let marker else { return "" }
    return " · " + marker.formatted(.percent.precision(.fractionLength(0)))
      + (remaining ? " of time left" : " of time elapsed")
  }
  var tooltip: String {
    guard let date = limit.reset else { return "No reset time reported · Show history" }
    return "Resets " + date.formatted(date: .abbreviated, time: .shortened) + markerDescription
      + " · Show history"
  }
  var content: some View {
    HStack(spacing: 8) {
      Text(limit.displayName).fixedSize(horizontal: false, vertical: true).frame(
        maxWidth: .infinity, alignment: .leading)
      Meter(limit: limit, remaining: remaining, tint: tint, marker: marker).frame(width: 56)
      Text(value).fontWeight(.semibold).foregroundStyle(
        limit.used >= 90 ? Color.red : Color.primary
      ).frame(minWidth: 48, alignment: .trailing)
      countdown
    }.font(.system(size: 12)).monospacedDigit().frame(minHeight: 29).contentShape(Rectangle())
      .background(
        RoundedRectangle(cornerRadius: 5).fill(
          selected ? tint.opacity(0.14) : Color.primary.opacity(hover ? 0.08 : 0)
        ).padding(
          .horizontal, -6))
  }
  var countdown: some View {
    HStack(spacing: 4) {
      if hover {
        Image(systemName: "chart.xyaxis.line")
      } else if limit.reset != nil {
        Image(systemName: "clock").font(.caption2)
      }
      Text(limit.reset == nil ? "—" : limit.countdown(now))
    }.font(.callout).foregroundStyle(Color.primary.opacity(0.8)).frame(
      width: 78, alignment: .trailing)
  }
}
