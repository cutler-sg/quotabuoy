import SwiftUI

struct Panel: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var monitor: Monitor
  let now: Date
  @State var provider: String?
  @State private var expanded: Set<String> = []
  @State var creditID: String?
  @State var timeline = false
  @State var target: QuotaTarget?
  @State var historyDays = 0
  @Environment(\.openSettings) private var openSettings
  private var remaining: Bool { monitor.options.remaining }
  private var accounts: [Account] {
    monitor.snapshot.accounts.sorted { $0.displayOrder < $1.displayOrder }
  }

  var body: some View {
    Group {
      if let creditID {
        CreditDetail(monitor: monitor, id: creditID, now: now) { self.creditID = nil }
      } else if timeline {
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
          }, resets: { timeline = true }, openCredit: { creditID = $0 },
          inspect: { event, reading in
            provider = reading.account.provider
            target = reading.target
            historyDays = 7
            monitor.dismiss(event)
          })
      }
    }.background(
      scheme == .dark
        ? Color(red: 0.14, green: 0.12, blue: 0.22).opacity(0.94)
        : Color(red: 0.97, green: 0.97, blue: 1).opacity(0.94)
    ).background { shortcuts }
  }

  // Shortcuts inside a closed menu are not reliably dispatched from the menu bar panel.
  private var shortcuts: some View {
    func settings(_ tab: Preferences.Tab) {
      monitor.settingsTab = tab
      NSApp.activate()
      openSettings()
    }
    return Group {
      Button("Settings") { settings(.general) }.keyboardShortcut(",")
      Button("Connection settings") { settings(.connection) }.keyboardShortcut("k")
      Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }.buttonStyle(.plain).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
  }

  private var detail: some View {
    let snapshot = monitor.snapshot
    let height = max(260, min(620, (NSScreen.main?.visibleFrame.height ?? 800) - 165))
    return VStack(spacing: 0) {
      HStack(spacing: 8) {
        Button {
          provider = nil
          target = nil
          historyDays = 0
        } label: {
          Label("All providers", systemImage: "chevron.left")
        }.buttonStyle(.plain).keyboardShortcut(.leftArrow, modifiers: .command)
        Spacer()
        Group {
          if monitor.busy {
            Text("Refreshing…")
          } else if let date = snapshot.checked {
            Text("Checked " + clock(date, now))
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
        Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.warning).padding(10)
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
        QuotaModePicker(remaining: $monitor.options.remaining)
        Label("Select a limit to chart", systemImage: "chart.xyaxis.line").font(.caption)
        Spacer()
        Button("Quit") { NSApp.terminate(nil) }.buttonStyle(.plain).help("Quit QuotaBuoy (⌘Q)")
      }.font(.callout).padding(.horizontal, 16).padding(.vertical, 9)
    }.frame(width: 382).fixedSize(horizontal: true, vertical: true)
  }

  private var list: some View {
    let rows = accounts.filter { provider == nil || $0.provider == provider }
    let active = rows.first { $0.id == target?.account } ?? rows.first
    return VStack(spacing: 0) {
      if let provider,
        let pins = monitor.options[pins: provider, connection: monitor.snapshot.connectionID]
      {
        ForEach([pins.primary, pins.secondary].compactMap { $0 }, id: \.self) { pinned in
          if !monitor.snapshot.readings.contains(where: { $0.target == pinned }) {
            HStack {
              Text(WindowLimit.displayName(for: pinned.label) + " · Unavailable")
                .foregroundStyle(.warning).font(.callout)
              Spacer()
              PinButton(provider: provider, target: pinned, monitor: monitor)
            }.padding(.horizontal, 16)
          }
        }
      }
      if rows.count > 1, let active {
        AccountComparison(monitor: monitor, accounts: rows, active: active.id, now: now) {
          target = $0
          historyDays = 0
        }
        Divider().padding(.horizontal, 16)
      }
      if let account = active {
        AccountView(
          account: account, now: now, remaining: remaining,
          multiple: rows.count > 1,
          expanded: $expanded, monitor: monitor,
          historyDays: account.id == target?.account ? historyDays : 0,
          target: $target
        ).id(account.id)
      }
    }
  }
}

private struct AccountView: View {
  @AppStorage("showExtraSpend") private var showExtraSpend = true
  @Environment(\.colorScheme) private var scheme
  let account: Account
  let now: Date
  let remaining: Bool
  let multiple: Bool
  @Binding var expanded: Set<String>
  @ObservedObject var monitor: Monitor
  var options: DisplayOptions { monitor.options }
  let historyDays: Int
  @Binding var target: QuotaTarget?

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
        if multiple || options[alias: account, connection: monitor.snapshot.connectionID] != nil {
          Text(monitor.snapshot.nickname(account, options)).fontWeight(.medium).lineLimit(1)
            .layoutPriority(1)
        }
        if let plan = account.usage?.plan {
          Text(plan).font(.callout).foregroundStyle(.primary.opacity(0.72)).lineLimit(1)
        }
        Spacer()
        if let balance = account.usage?.balance {
          Text(dollars(balance)).bold().foregroundStyle(balance < 20 ? Color.critical : .primary)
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
          .warning)
      }
      if let usage = account.usage {
        let chart = usage.chartWindow(selected: target?.account == account.id ? target?.label : nil)
        ForEach(Array(usage.windows.enumerated()), id: \.offset) { _, limit in
          HStack(spacing: 8) {
            LimitRow(
              limit: limit, tint: Account.dialColor(account.provider, dark: scheme == .dark),
              now: now, remaining: remaining, selected: chart?.label == limit.label,
              marker: account.fresh(now, options) ? limit.marker(at: now, options: options) : nil
            ) { target = QuotaTarget(account: account.id, label: limit.label) }
            PinButton(
              provider: account.provider,
              target: QuotaTarget(account: account.id, label: limit.label), monitor: monitor)
          }
        }
        if let chart {
          Burndown(
            account: account, limit: chart, demo: monitor.demo, now: now, options: options,
            days: historyDays
          )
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
              first.urgent(now, lead: options.lead) ? Color.warning : .primary.opacity(0.85)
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
        if showExtraSpend {
          ExtraSpendRow(account: account, now: now, options: options, detail: true)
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
    limit.displayName + ", " + limit.spoken(now, remaining: remaining) + markerDescription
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
      // A slight tightening keeps names such as "Claude and GPT · 5 hours" on one line.
      ViewThatFits(in: .horizontal) {
        Text(limit.displayName).lineLimit(1)
        Text(limit.displayName).font(.system(size: 11)).tracking(-0.2).lineLimit(1)
        Text(limit.displayName).fixedSize(horizontal: false, vertical: true)
      }.frame(maxWidth: .infinity, alignment: .leading)
      Meter(limit: limit, remaining: remaining, tint: tint, marker: marker).frame(width: 46)
      Text(value).fontWeight(.semibold).foregroundStyle(
        limit.critical(now) ? Color.critical : Color.primary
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
      } else if limit.reset != nil && !limit.due(now) {
        Image(systemName: "clock").font(.caption2)
      }
      Text(limit.reset == nil ? "—" : limit.countdown(now)).lineLimit(1).minimumScaleFactor(0.8)
    }.font(.callout).foregroundStyle(Color.primary.opacity(0.8)).frame(
      width: 67, alignment: .trailing)
  }
}

func counted(_ count: Int, _ noun: String) -> String {
  "\(count) \(noun)" + (count == 1 ? "" : "s")
}

// A bare time reads as today, so older dates carry their weekday.
func clock(_ date: Date, _ now: Date) -> String {
  Calendar.current.isDate(date, inSameDayAs: now)
    ? date.formatted(date: .omitted, time: .shortened)
    : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
}

// AppKit's segmented control intermittently ignores a fixed width in the panel and clips at the edge.
struct Segments<Value: Hashable>: View {
  let name: String
  let options: [(value: Value, title: String, width: CGFloat)]
  @Binding var selection: Value

  var body: some View {
    HStack(spacing: 0) {
      ForEach(options, id: \.value) { option in
        let selected = selection == option.value
        Button {
          selection = option.value
        } label: {
          Text(option.title).fontWeight(selected ? .semibold : .regular).lineLimit(1)
            .frame(width: option.width, height: 21).contentShape(Rectangle())
            .background(
              RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(selected ? 0.15 : 0)))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
      }
    }.font(.system(size: 11)).padding(2)
      .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.07)))
      .accessibilityElement(children: .contain).accessibilityLabel(name)
  }
}

struct QuotaModePicker: View {
  @Binding var remaining: Bool
  var body: some View {
    Segments(
      name: "Quota display", options: [(false, "Used", 48), (true, "Remaining", 74)],
      selection: $remaining)
  }
}

struct PinButton: View {
  @Environment(\.colorScheme) private var scheme
  let provider: String
  let target: QuotaTarget
  @ObservedObject var monitor: Monitor

  var body: some View {
    let connection = monitor.snapshot.connectionID
    let pins = monitor.options[pins: provider, connection: connection]
    let primary = pins?.primary == target
    let secondary = pins?.secondary == target
    let full = !primary && !secondary && pins?.secondary != nil
    let hint =
      primary
      ? "Unpin from ring"
      : secondary
        ? "Unpin from overview"
        : full
          ? "Unpin a limit first" : pins == nil ? "Pin to ring and overview" : "Pin to overview"
    Button {
      monitor.options[pins: provider, connection: connection] = OverviewPins.toggling(
        target, in: pins)
    } label: {
      Image(systemName: primary || secondary ? "pin.fill" : "pin")
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(
          primary
            ? Account.dialColor(provider, dark: scheme == .dark)
            : secondary ? Color.primary : Color.secondary
        )
        .frame(width: 22, height: 26).contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(full).help(hint)
      .accessibilityLabel(hint + " · " + WindowLimit.displayName(for: target.label))
  }
}
