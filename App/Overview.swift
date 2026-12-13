import SwiftUI

struct Overview: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var monitor: Monitor
  let now: Date
  @Binding var remaining: Bool
  @Environment(\.openSettings) private var openSettings
  let select: (String, QuotaTarget?) -> Void
  let resets: () -> Void
  private func settings(_ tab: Preferences.Tab) {
    monitor.settingsTab = tab
    NSApp.activate()
    openSettings()
  }
  private var snapshot: Snapshot { monitor.snapshot }
  private var dark: Bool { scheme == .dark }
  private var options: DisplayOptions { monitor.options }

  private func summary(_ risk: Reading?, _ stale: Account?) -> (String, String) {
    if let stale {
      return (
        stale.title + (stale.fetched == nil ? " unavailable" : " · cached data"),
        stale.issue ?? "Waiting for a fresh reading"
      )
    }
    if let risk, let pace = risk.limit.pace, let reset = risk.limit.reset {
      let gap = Duration.seconds(reset.timeIntervalSince(pace.exhaustion)).formatted(
        .units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
      return (
        risk.account.title + " may run out "
          + pace.rounded.formatted(.dateTime.weekday(.abbreviated).hour().minute()),
        risk.limit.displayName + " · " + gap + " before reset"
      )
    }
    if let event = snapshot.events(at: now).first(where: { $0.window != nil }) {
      return (
        "Next refill · " + event.account.title,
        (event.window?.displayName ?? "") + " · "
          + event.date.formatted(.relative(presentation: .numeric))
      )
    }
    return ("\(snapshot.providers.count) providers", "\(snapshot.windows.count) quota windows")
  }

  var body: some View {
    let providers = snapshot.providers
    let stale = snapshot.accounts.first { !$0.fresh(now, options) }
    let risk = snapshot.firstRisk(now, options: options)
    let copy = summary(risk, stale)
    let credit = snapshot.events(at: now).first {
      $0.grant != nil && $0.date.timeIntervalSince(now) <= options.lead
    }
    let height = max(168, min(560, (NSScreen.main?.visibleFrame.height ?? 800) - 205))
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Text("QuotaBuoy").font(.system(size: 14, weight: .semibold))
        if monitor.demo { Text("Demo").foregroundStyle(.secondary) }
        Spacer()
        Picker("Quota display", selection: $remaining) {
          Text("Used").tag(false)
          Text("Remaining").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(width: 141).controlSize(.small)
      }.padding(.horizontal, 17).frame(height: 42)
      if let issue = snapshot.issue {
        Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(7)
      }
      if providers.isEmpty {
        if monitor.connection == nil && !monitor.demo {
          Button("Connect CLIProxyAPI") { settings(.connection) }.buttonStyle(.borderedProminent)
            .font(.body).padding(24)
        } else {
          Text(monitor.busy ? "Checking accounts…" : "No enabled accounts").font(.body).padding(24)
        }
      } else {
        Button {
          if let stale {
            select(stale.provider, QuotaTarget(account: stale.id, label: ""))
          } else if let risk {
            select(risk.account.provider, risk.target)
          } else {
            resets()
          }
        } label: {
          HStack(spacing: 14) {
            HStack(spacing: 8) {
              ForEach(providers.prefix(6)) { dial in
                Dial(provider: dial.id, fraction: dial.peak?.fillFraction(remaining: remaining))
                  .scaleEffect(1.25).frame(
                    width: 20, height: 20)
              }
              if providers.count > 6 { Text("+\(providers.count - 6)") }
            }
            VStack(alignment: .leading, spacing: 4) {
              Text(copy.0).font(.system(size: 13, weight: .semibold))
              Text(copy.1).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.8))
            }.lineLimit(2)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption)
          }.padding(.horizontal, 18).frame(height: 66)
            .background(Color.primary.opacity(dark ? 0.13 : 0.055))
            .overlay(alignment: .top) {
              Rectangle().fill(Color.primary.opacity(0.13)).frame(height: 1)
            }.overlay(alignment: .bottom) {
              Rectangle().fill(Color.primary.opacity(0.13)).frame(height: 1)
            }
        }.help("View quota details")
        let rows = VStack(spacing: 0) {
          ForEach(providers) { dial in
            let group = snapshot.accounts.filter { $0.provider == dial.id }
            if let account = group.first(where: {
              $0.usage?.windows.contains(where: { $0 == dial.peak }) == true
            }) ?? group.first {
              ProviderRow(
                dial: dial, account: account, now: now, remaining: remaining,
                options: options,
                subtitle: group.count > 1
                  ? account.shortID + " · " + (dial.peak?.displayName ?? "No quota")
                  : dial.subtitle(accounts: snapshot.accounts, now: now, remaining: remaining)
              ) {
                select(dial.id, QuotaTarget(account: account.id, label: ""))
              }
            }
          }
        }
        if CGFloat(providers.count) * 56 > height {
          ScrollView { rows }.frame(height: height)
        } else {
          rows
        }
      }
      if let credit {
        Divider()
        Button(action: resets) {
          HStack {
            Image(systemName: "bell")
            Text(
              credit.account.title + " reset expires "
                + credit.date.formatted(.relative(presentation: .numeric)))
            Spacer()
            Image(systemName: "chevron.right")
          }.padding(.horizontal, 16).frame(height: 36).contentShape(Rectangle())
        }.font(.callout).foregroundStyle(.orange)
      }
      Divider()
      HStack(spacing: 6) {
        Button(action: resets) {
          Label(
            "\(providers.count) providers · \(snapshot.windows.count) windows",
            systemImage: "calendar")
        }.help("All refills and manual reset expiries")
        Spacer(minLength: 0)
        Text(
          monitor.busy
            ? "Checking…"
            : snapshot.checked.map { "Checked " + $0.formatted(date: .omitted, time: .shortened) }
              ?? "Not checked"
        ).foregroundStyle(.secondary)
        Button {
          if !monitor.demo, let url = monitor.connection?.endpoint.dashboard {
            NSWorkspace.shared.open(url)
          }
        } label: {
          Image(systemName: "arrow.up.right.square").font(.system(size: 13)).frame(
            width: 22, height: 24)
        }
        .help("Open CLIProxyAPI quotas in the default browser").accessibilityLabel(
          "Open CLIProxyAPI quotas in browser"
        ).disabled(monitor.demo || monitor.connection == nil)
        Button {
          settings(.general)
        } label: {
          Image(systemName: "gearshape").frame(width: 22, height: 24)
        }
        .keyboardShortcut(",").accessibilityLabel("Settings").help("Settings (⌘,)")
        Button(action: monitor.refresh) {
          Image(systemName: "arrow.clockwise").frame(width: 22, height: 24)
        }
        .keyboardShortcut("r").accessibilityLabel("Refresh").help("Refresh (⌘R)")
        .disabled(
          monitor.busy || (snapshot.retry ?? .distantPast) > now
            || (!monitor.demo && monitor.connection == nil))
      }.padding(.leading, 17).padding(.trailing, 12).frame(height: 39)
    }.buttonStyle(.plain).font(.system(size: 11, weight: .regular)).foregroundStyle(
      dark ? Color.white : Color.black
    ).frame(width: 382)
      .fixedSize(horizontal: true, vertical: true)
      .contextMenu {
        Button("Settings…") { settings(.general) }
        Button("Connection settings…") { settings(.connection) }.keyboardShortcut("k")
        Divider()
        Button("Quit QuotaBuoy") { NSApp.terminate(nil) }.keyboardShortcut("q")
      }
  }
}

private struct ProviderRow: View {
  @Environment(\.colorScheme) private var scheme
  let dial: ProviderDial
  let account: Account
  let now: Date
  let remaining: Bool
  let options: DisplayOptions
  let subtitle: String
  let select: () -> Void
  @State private var hover = false
  private var timeHint: String {
    guard account.fresh(now, options), let marker = dial.peak?.marker(at: now, options: options)
    else { return "View quotas and history" }
    return "Tick · " + marker.formatted(.percent.precision(.fractionLength(0)))
      + (remaining ? " of time left" : " of time elapsed")
  }

  var body: some View {
    let tint = Account.dialColor(dial.id, dark: scheme == .dark)
    Button(action: select) {
      HStack(spacing: 9) {
        ProviderMark(provider: dial.id).frame(width: 20, height: 20)
        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 5) {
            Text(dial.title).font(.system(size: 13, weight: .bold))
            if dial.stale { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
          }
          if !account.fresh(now, options), let date = account.fetched {
            Text("Cached " + date.formatted(.relative(presentation: .numeric))).foregroundStyle(
              .orange)
          } else {
            Text(subtitle).foregroundStyle(.primary.opacity(0.75))
          }
        }.lineLimit(1)
        Spacer(minLength: 0)
        if let peak = dial.peak {
          Meter(
            limit: peak, remaining: remaining, tint: tint,
            marker: account.fresh(now, options) ? peak.marker(at: now, options: options) : nil
          ).frame(width: 94)
          VStack(alignment: .trailing, spacing: 2) {
            Text(remaining ? peak.remainingPercent : peak.percent)
              .font(.system(size: 15, weight: .semibold)).foregroundStyle(
                peak.used >= 90 ? Color.red : (scheme == .dark ? .white : .black))
            Text(peak.reset == nil ? "—" : peak.countdown(now)).foregroundStyle(
              .primary.opacity(0.75))
          }.frame(width: 54, alignment: .trailing)
        } else {
          Text(account.usage?.balance.map(dollars) ?? "—").font(.headline)
        }
      }.frame(height: 56).contentShape(Rectangle())
        .background(
          RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(hover ? 0.07 : 0)).padding(
            .horizontal, -9
          ).padding(.vertical, 3))
    }.onHover { hover = $0 }.help(timeHint).accessibilityHint(Text(timeHint))
      .overlay(alignment: .bottom) {
        Rectangle().fill(Color.primary.opacity(0.13)).frame(height: 1)
      }.padding(.horizontal, 17)
  }
}
