import SwiftUI

struct Overview: View {
  @Environment(\.colorScheme) private var scheme
  @ObservedObject var monitor: Monitor
  let now: Date
  @Binding var remaining: Bool
  @Environment(\.openSettings) private var openSettings
  let select: (String, QuotaTarget?) -> Void
  let resets: () -> Void
  let openCredit: (String) -> Void
  let inspect: (EarlyReset, Reading) -> Void
  private func settings(_ tab: Preferences.Tab) {
    monitor.settingsTab = tab
    NSApp.activate()
    openSettings()
  }
  private var snapshot: Snapshot { monitor.snapshot }
  private var dark: Bool { scheme == .dark }
  private var options: DisplayOptions { monitor.options }

  @AppStorage("hiddenProviders") private var hidden = ""
  @AppStorage("showExtraSpend") private var showExtraSpend = true
  @State private var messageID: String?

  private func summary(_ message: Highlight?) -> (String, String) {
    switch message {
    case .offline(let issue, let last):
      let retry = snapshot.retry.flatMap { $0 > now ? $0 : nil }
      return (
        issue,
        [
          last.map { "Showing readings from " + clock($0, now) },
          retry.map { "Next try " + clock($0, now) },
        ].compactMap { $0 }.joined(separator: " · ")
      )
    case .stale(let account):
      return (
        snapshot.title(account, options)
          + (account.fetched == nil ? " unavailable" : " · cached data"),
        account.issue ?? "Waiting for a fresh reading"
      )
    case .risk(let reading):
      let limit = reading.limit
      if let pace = limit.risk(at: now, options: options), let reset = limit.reset {
        let gap = Duration.seconds(reset.timeIntervalSince(pace.exhaustion)).formatted(
          .units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 2))
        return (
          snapshot.title(reading.account, options) + " may run out "
            + pace.rounded.formatted(.dateTime.weekday(.abbreviated).hour().minute()),
          limit.displayName + " · " + gap + " before reset"
        )
      }
      return (
        snapshot.title(reading.account, options) + " · "
          + (remaining ? limit.remainingPercent + " left" : limit.percent + " used"),
        limit.displayName
          + (limit.reset == nil
            ? "" : limit.due(now) ? " · Reset due" : " · refills in " + limit.countdown(now))
      )
    case .expiry(let account, let date):
      return (
        snapshot.title(account, options) + " · Manual reset",
        "Expires " + date.formatted(.relative(presentation: .numeric))
      )
    case .early(let event, let reading):
      return (
        snapshot.title(reading.account, options) + " · Possible early reset",
        reading.limit.displayName + " · " + event.change + " used · "
          + event.date.formatted(date: .omitted, time: .shortened)
      )
    case .refill(let reading):
      let limit = reading.limit
      let prefix = limit.weeklyPriority > 0 ? "Next weekly refill" : "Next refill"
      let value = remaining ? limit.remainingPercent + " left" : limit.percent + " used"
      let name = limit.displayName == "Weekly" ? "" : limit.displayName + " · "
      return (
        prefix + " · " + snapshot.title(reading.account, options),
        name + "In " + limit.countdown(now) + " · " + value
      )
    case nil:
      return (
        counted(snapshot.providers.count, "provider"),
        counted(snapshot.windows.count, "quota window")
      )
    }
  }

  private func open(_ message: Highlight?) {
    switch message {
    case .offline: settings(.connection)
    case .stale(let account): select(account.provider, QuotaTarget(account: account.id, label: ""))
    case .risk(let reading), .refill(let reading): select(reading.account.provider, reading.target)
    case .early(let event, let reading): inspect(event, reading)
    case .expiry, nil: resets()
    }
  }

  private func banner(_ providers: [ProviderDial]) -> some View {
    let visible = snapshot.menuDials(hidden: hidden, options: options)
    let rings = visible.isEmpty ? providers : visible
    let messages = snapshot.highlights(
      at: now, options: options, dials: rings, notices: monitor.notices)
    let index = messages.firstIndex { $0.id == messageID } ?? 0
    let current = messages.isEmpty ? nil : messages[index]
    let copy = summary(current)
    let warning: Bool =
      switch current {
      case .refill, nil: false
      case .expiry(_, let date): date.timeIntervalSince(now) <= options.lead
      default: true
      }
    return HStack(spacing: 6) {
      Button {
        open(current)
      } label: {
        HStack(spacing: 11) {
          HStack(spacing: 6) {
            ForEach(rings.prefix(4)) { dial in
              Dial(provider: dial.id, fraction: dial.peak?.fillFraction(remaining: remaining))
                .scaleEffect(1.2).frame(width: 19, height: 19)
            }
            if rings.count > 4 { Text("+\(rings.count - 4)") }
          }
          VStack(alignment: .leading, spacing: 3) {
            Text(copy.0).font(.system(size: 13, weight: .semibold))
              .foregroundStyle(warning ? Color.warning : Color.primary)
            Text(copy.1).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.8))
          }.lineLimit(2).fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 0)
        }.contentShape(Rectangle())
      }.help(copy.0 + " · " + copy.1)
      if case .early(let event, _) = current {
        Button {
          monitor.dismiss(event)
          messageID = nil
        } label: {
          Image(systemName: "xmark.circle.fill").frame(width: 18, height: 28)
        }.accessibilityLabel("Dismiss possible early reset")
      }
      if messages.count > 1 {
        HStack(spacing: 0) {
          ForEach([-1, 1], id: \.self) { step in
            Button {
              messageID = messages[(index + step + messages.count) % messages.count].id
            } label: {
              Image(systemName: step == 1 ? "chevron.right" : "chevron.left")
                .font(.caption.bold()).frame(width: 22, height: 28).contentShape(Rectangle())
            }.accessibilityLabel(step == 1 ? "Next message" : "Previous message")
              .help(step == 1 ? "Next message" : "Previous message")
          }
        }.overlay(alignment: .bottom) {
          HStack(spacing: 3) {
            if messages.count <= 5 {
              ForEach(messages.indices, id: \.self) { i in
                Circle().fill(Color.primary.opacity(i == index ? 1 : 0.25)).frame(
                  width: 4, height: 4)
              }
            } else {
              Text("\(index + 1)/\(messages.count)").font(.caption2)
            }
          }.offset(y: 6).allowsHitTesting(false)
        }.accessibilityValue("\(index + 1) of \(messages.count)")
      }
    }.padding(.leading, 16).padding(.trailing, 11).frame(minHeight: 66)
      .background(Color.primary.opacity(dark ? 0.13 : 0.055))
      .onChange(of: messages.first?.id) { _, _ in messageID = nil }
  }

  private var setup: some View {
    VStack(spacing: 10) {
      Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
        .accessibilityHidden(true)
      Text("See every AI quota in one place").font(.system(size: 15, weight: .semibold))
      Text(
        "Connect your CLIProxyAPI server with its URL and management key. QuotaBuoy finds your accounts and keeps the key in Keychain."
      ).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75))
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      Button("Connect CLIProxyAPI") { settings(.connection) }.buttonStyle(.borderedProminent)
        .controlSize(.large).font(.body).padding(.top, 4)
      Link(
        "What is CLIProxyAPI?",
        destination: URL(string: "https://github.com/router-for-me/CLIProxyAPI")!
      ).foregroundStyle(Color.accentColor)
    }.padding(.horizontal, 36).padding(.top, 14).padding(.bottom, 24)
  }

  private func unreachable(_ issue: String) -> some View {
    VStack(spacing: 10) {
      Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.warning)
        .font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
      if let retry = snapshot.retry, retry > now { Text("Next try " + clock(retry, now)) }
      HStack {
        Button("Try again", action: monitor.refresh)
          .disabled((snapshot.retry ?? .distantPast) > now)
        Button("Connection settings") { settings(.connection) }
      }.buttonStyle(.bordered).font(.body)
    }.padding(.horizontal, 24).padding(.vertical, 22).frame(maxWidth: .infinity)
  }

  var body: some View {
    let providers = snapshot.providers(options: options)
    let height = max(168, min(560, (NSScreen.main?.visibleFrame.height ?? 800) - 205))
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        Text("QuotaBuoy").font(.system(size: 14, weight: .semibold))
        if monitor.demo { Text("Demo").foregroundStyle(.secondary) }
        Spacer()
        if !monitor.needsSetup {
          QuotaModePicker(remaining: $remaining)
        }
      }.padding(.horizontal, 17).frame(height: 42)
      if providers.isEmpty {
        if monitor.needsSetup {
          setup
        } else if let issue = snapshot.issue, !monitor.busy {
          unreachable(issue)
        } else {
          Text(monitor.busy ? "Checking accounts…" : "No enabled accounts").font(.body).padding(24)
        }
      } else {
        banner(providers)
      }
      #if ICLOUD_MIRROR
        SharingNotice(publisher: monitor.publisher) { settings(.cloud) }
      #endif
      let rows = VStack(spacing: 0) {
        ForEach(providers) { dial in
          let group = snapshot.accounts.filter { $0.provider == dial.id }
          VStack(spacing: 0) {
            if group.count > 1 {
              AccountGroup(monitor: monitor, dial: dial, accounts: group, now: now) {
                select(dial.id, $0)
              }
            } else if let pins = dial.pins, pins.secondary != nil || dial.primary == nil {
              PinnedProvider(
                dial: dial, pins: pins, now: now,
                options: options
              ) { select(dial.id, $0) }
            } else if let account = dial.primary?.account ?? group.first {
              ProviderRow(
                dial: dial, account: account, now: now, remaining: remaining,
                options: options,
                subtitle: dial.subtitle(accounts: snapshot.accounts, now: now, remaining: remaining),
                explained: snapshot.explains(account)
              ) {
                select(dial.id, dial.pins?.primary ?? QuotaTarget(account: account.id, label: ""))
              }
            }
            if showExtraSpend && group.count == 1, let account = group.first {
              ExtraSpendRow(
                account: account, now: now, options: options,
                pinned: dial.pins != nil && (dial.pins?.secondary != nil || dial.primary == nil)
              )
              .padding(.horizontal, 17)
            }
          }.overlay(alignment: .bottom) { Divider().padding(.horizontal, 17) }
        }
        CreditSection(monitor: monitor, now: now, open: openCredit)
      }
      ViewThatFits(in: .vertical) {
        rows.fixedSize(horizontal: false, vertical: true)
        ScrollView { rows }.frame(height: height)
      }.frame(maxHeight: height)
      Divider()
      HStack(spacing: 6) {
        if !providers.isEmpty {
          Button(action: resets) {
            Label(
              snapshot.accounts.count > providers.count
                ? counted(providers.count, "provider") + " · "
                  + counted(snapshot.accounts.count, "account")
                : counted(providers.count, "provider") + " · "
                  + counted(snapshot.windows.count, "window"),
              systemImage: "calendar")
          }.help("All refills and manual reset expiries")
        }
        Spacer(minLength: 0)
        Text(
          monitor.busy
            ? "Checking…"
            : snapshot.checked.map { "Checked " + clock($0, now) }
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
        Button(action: monitor.refresh) {
          Image(systemName: "arrow.clockwise").frame(width: 22, height: 24)
        }
        .keyboardShortcut("r").accessibilityLabel("Refresh").help("Refresh (⌘R)")
        .disabled(
          monitor.busy || (snapshot.retry ?? .distantPast) > now
            || (!monitor.demo && monitor.connection == nil && !monitor.creditSettings.eleven))
        Menu {
          commands
        } label: {
          Image(systemName: "gearshape").frame(width: 22, height: 24)
        }.menuStyle(.button).menuIndicator(.hidden).fixedSize()
          .accessibilityLabel("Settings and Quit").help("Settings (⌘,) and Quit (⌘Q)")
      }.padding(.leading, 17).padding(.trailing, 12).frame(height: 39)
    }.buttonStyle(.plain).font(.system(size: 11, weight: .regular)).foregroundStyle(
      dark ? Color.white : Color.black
    ).frame(width: 382)
      .fixedSize(horizontal: true, vertical: true)
      .contextMenu { commands }
  }

  @ViewBuilder private var commands: some View {
    Button("Settings…") { settings(.general) }
    Button("Connection settings…") { settings(.connection) }
    Divider()
    Button("Quit QuotaBuoy") { NSApp.terminate(nil) }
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
  // The banner already dates readings that stopped together when the connection failed.
  let explained: Bool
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
            if dial.pins != nil {
              Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
            }
            if dial.stale { Image(systemName: "exclamationmark.circle").foregroundStyle(.warning) }
          }
          if !explained, !account.fresh(now, options), let date = account.fetched {
            Text("Cached " + date.formatted(.relative(presentation: .numeric))).foregroundStyle(
              .warning)
          } else {
            Text(subtitle).truncationMode(.middle).foregroundStyle(.primary.opacity(0.75))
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
                peak.critical(now) ? Color.critical : (scheme == .dark ? .white : .black))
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
      .accessibilityLabel(
        [dial.title, subtitle, dial.peak?.spoken(now, remaining: remaining)].compactMap { $0 }
          .joined(separator: ", ")
          + (account.fresh(now, options) ? "" : ", cached"))
      .padding(.horizontal, 17)
  }
}

private struct PinnedProvider: View {
  @Environment(\.colorScheme) private var scheme
  let dial: ProviderDial
  let pins: OverviewPins
  let now: Date
  let options: DisplayOptions
  let select: (QuotaTarget) -> Void
  @State private var hovered: QuotaTarget?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button {
        select(pins.primary)
      } label: {
        HStack(spacing: 8) {
          ProviderMark(provider: dial.id).frame(width: 18, height: 18)
          Text(dial.title).font(.system(size: 13, weight: .bold))
          if dial.stale { Image(systemName: "exclamationmark.circle").foregroundStyle(.warning) }
          Spacer()
        }.contentShape(Rectangle())
      }.help("Open provider and edit pins")
      line(pins.primary, dial.primary, ring: true)
      if let second = pins.secondary { line(second, dial.secondary, ring: false) }
    }.frame(height: pins.secondary == nil ? 56 : 86)
      .padding(.horizontal, 17)
  }

  private func line(_ target: QuotaTarget, _ reading: Reading?, ring: Bool) -> some View {
    let title = WindowLimit.displayName(for: target.label)
    let fresh = reading?.account.fresh(now, options) == true
    let hint = (ring ? "Menu bar ring" : "Overview only") + " · " + title
    return Button {
      select(target)
    } label: {
      HStack(spacing: 6) {
        Group {
          if ring { Image(systemName: "pin.fill").font(.caption2) } else { Color.clear }
        }.frame(width: 20, height: 16).foregroundStyle(.secondary)
        Text(title).lineLimit(1).truncationMode(.middle)
          .foregroundStyle(.primary.opacity(0.8)).frame(maxWidth: .infinity, alignment: .leading)
        if let limit = reading?.limit {
          Meter(
            limit: limit, remaining: options.remaining,
            tint: Account.dialColor(dial.id, dark: scheme == .dark),
            marker: fresh ? limit.marker(at: now, options: options) : nil
          ).frame(width: 70)
          Text(options.remaining ? limit.remainingPercent : limit.percent)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(limit.critical(now) ? Color.critical : Color.primary)
            .frame(width: 49, alignment: .trailing)
          Text(fresh ? (limit.reset == nil ? "—" : limit.countdown(now)) : "Cached")
            .foregroundStyle(fresh ? Color.primary.opacity(0.75) : .warning)
            .frame(width: 55, alignment: .trailing)
        } else {
          Text("Unavailable").foregroundStyle(.warning)
        }
      }.monospacedDigit().frame(height: 26).contentShape(Rectangle())
        .background(
          RoundedRectangle(cornerRadius: 5).fill(
            Color.primary.opacity(hovered == target ? 0.08 : 0)))
    }.help(hint).accessibilityHint(hint)
      .accessibilityLabel(
        [dial.title, title, reading?.limit.spoken(now, remaining: options.remaining) ?? "Unavailable"]
          .joined(separator: ", ") + (reading != nil && !fresh ? ", cached" : ""))
      .onHover { hovered = $0 ? target : nil }
  }
}

struct ExtraSpendRow: View {
  @Environment(\.colorScheme) private var scheme
  let account: Account
  let now: Date
  let options: DisplayOptions
  var detail = false
  var pinned = false

  private func amount(_ spend: ExtraSpend) -> String {
    let spent = (spend.cents / 100).formatted(.number.precision(.fractionLength(2)))
    let cap =
      spend.cap.map { " / " + ($0 / 100).formatted(.number.precision(.fractionLength(0...2))) }
      ?? ""
    return "Extra · " + spend.currency + " " + spent + cap
  }

  var body: some View {
    if let usage = account.usage,
      let spend = detail ? usage.extraSpend : usage.overviewSpend(at: now)
    {
      let tint =
        scheme == .dark
        ? Color(red: 1, green: 0.77, blue: 0.39) : Color(red: 0.58, green: 0.27, blue: 0)
      VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: pinned ? 6 : 9) {
          Text(amount(spend)).frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
          if let percent = spend.percent {
            let meter = WindowLimit(label: "Extra spending", used: percent)
            Meter(limit: meter, tint: tint).frame(width: pinned ? 70 : 94)
            Text(meter.percent).frame(width: pinned ? 49 : 54, alignment: .trailing)
            if pinned { Color.clear.frame(width: 55, height: 1) }
          }
        }.fontWeight(.semibold)
        if let status = spend.status { Text(status) }
        if !account.fresh(now, options) { Text("Cached spending") }
      }.font(.system(size: 11)).monospacedDigit().foregroundStyle(tint)
        .padding(.leading, detail ? 0 : 29).padding(.bottom, 9)
        .accessibilityElement(children: .combine)
    }
  }
}
