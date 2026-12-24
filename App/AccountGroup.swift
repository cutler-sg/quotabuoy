import SwiftUI

struct AccountGroup: View {
  @ObservedObject var monitor: Monitor
  let dial: ProviderDial
  let accounts: [Account]
  let now: Date
  let select: (QuotaTarget?) -> Void
  @Environment(\.colorScheme) private var scheme
  private var options: DisplayOptions { monitor.options }
  private var snapshot: Snapshot { monitor.snapshot }
  @AppStorage("showExtraSpend") private var showExtraSpend = true
  private var collapsed: Bool { options[collapsed: dial.id, connection: snapshot.connectionID] }
  private var tint: Color { Account.dialColor(dial.id, dark: scheme == .dark) }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        Button {
          monitor.options[collapsed: dial.id, connection: snapshot.connectionID] = !collapsed
        } label: {
          HStack(spacing: 9) {
            ProviderMark(provider: dial.id).frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 5) {
                Text(dial.title).font(.system(size: 13, weight: .bold))
                Text("\(accounts.count)").font(.caption.bold()).padding(.horizontal, 5)
                  .background(.primary.opacity(0.12), in: Capsule())
                if dial.stale {
                  Image(systemName: "exclamationmark.circle").foregroundStyle(.warning)
                }
                Image(systemName: collapsed ? "chevron.right" : "chevron.down").foregroundStyle(
                  .secondary)
              }
              if collapsed, let reading = dial.primary {
                Text(
                  snapshot.nickname(reading.account, options) + " · " + reading.limit.displayName
                )
                .foregroundStyle(.primary.opacity(0.75)).lineLimit(1)
              }
            }
            Spacer(minLength: 0)
            if collapsed {
              if let reading = dial.primary {
                meter(reading.account, reading.limit)
              } else {
                Text(dial.pins == nil ? "Unavailable" : "Pin unavailable").foregroundStyle(.warning)
              }
            }
          }.frame(height: collapsed ? 56 : 36).contentShape(Rectangle())
        }.help(collapsed ? "Show all accounts" : "Collapse to the menu bar reading")
          .accessibilityLabel(groupLabel).accessibilityValue(collapsed ? "Collapsed" : "Expanded")
        if !collapsed {
          Button {
            select(dial.primary?.target)
          } label: {
            Text("Compare").foregroundStyle(.primary.opacity(0.75)).frame(height: 36)
              .padding(.leading, 10).contentShape(Rectangle())
          }.help("Compare quota windows and view history")
        }
      }
      if !collapsed {
        ForEach(accounts) { account in
          let targets = account.overviewTargets(dial.pins)
          if targets.isEmpty { row(account, nil) }
          ForEach(targets, id: \.self) { row(account, $0) }
          if showExtraSpend { ExtraSpendRow(account: account, now: now, options: options) }
        }
        if let pins = dial.pins {
          ForEach([pins.primary, pins.secondary].compactMap { $0 }, id: \.self) { pin in
            if !accounts.contains(where: { $0.id == pin.account }) {
              HStack {
                PinButton(provider: dial.id, target: pin, monitor: monitor)
                Text("Pinned account unavailable").foregroundStyle(.warning)
                Spacer()
              }
            }
          }
        }
        Color.clear.frame(height: 6)
      }
    }.padding(.horizontal, 17)

  }

  private var groupLabel: String {
    let reading = collapsed ? dial.primary : nil
    return [
      dial.title, "\(accounts.count) accounts",
      reading.map { snapshot.nickname($0.account, options) + " " + $0.limit.displayName },
      reading?.limit.spoken(now, remaining: options.remaining),
      dial.stale ? "Check account" : nil,
    ].compactMap { $0 }.joined(separator: ", ")
  }

  private func row(_ account: Account, _ target: QuotaTarget?) -> some View {
    let limit = account.usage?.windows.first { $0.label == target?.label }
    let name = snapshot.nickname(account, options)
    return HStack(spacing: 7) {
      if let target {
        PinButton(provider: dial.id, target: target, monitor: monitor)
      } else {
        Color.clear.frame(width: 22)
      }
      Button {
        select(target ?? QuotaTarget(account: account.id, label: ""))
      } label: {
        HStack(spacing: 9) {
          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
              Text(name).font(.system(size: 12, weight: .semibold))
              if dial.pins == nil, let target, dial.primary?.target == target {
                Circle().stroke(tint, lineWidth: 1.5).frame(width: 7, height: 7)
                  .accessibilityLabel("Automatic menu bar ring")
              }
            }
            Text(
              [account.usage?.plan, target.map { WindowLimit.displayName(for: $0.label) }]
                .compactMap { $0 }.joined(separator: " · ")
            ).foregroundStyle(.primary.opacity(0.75))
          }.lineLimit(1)
          Spacer(minLength: 0)
          if let limit {
            meter(account, limit)
          } else {
            Text(target != nil ? "Pin unavailable" : account.issue == nil ? "No quota" : "Check account").foregroundStyle(.warning)
          }
        }.frame(height: 41).contentShape(Rectangle())
      }.help(
        (target != nil && dial.primary?.target == target ? "Menu bar ring · " : "")
          + "Compare accounts and inspect " + name
      ).accessibilityLabel(
        [
          dial.title, name, target.map { WindowLimit.displayName(for: $0.label) },
          limit?.spoken(now, remaining: options.remaining) ?? "Unavailable",
          account.fresh(now, options) ? nil : "Cached",
        ].compactMap { $0 }.joined(separator: ", "))
    }
  }

  @ViewBuilder private func meter(_ account: Account, _ limit: WindowLimit) -> some View {
    let fresh = account.fresh(now, options)
    Meter(
      limit: limit, remaining: options.remaining, tint: tint,
      marker: fresh ? limit.marker(at: now, options: options) : nil
    ).frame(width: 94)
    VStack(alignment: .trailing, spacing: 2) {
      Text(options.remaining ? limit.remainingPercent : limit.percent)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(limit.critical(now) ? Color.critical : Color.primary)
      Text(fresh ? (limit.reset == nil ? "—" : limit.countdown(now)) : "Cached")
        .foregroundStyle(fresh ? Color.primary.opacity(0.75) : .warning)
    }.monospacedDigit().frame(width: 54, alignment: .trailing)
  }
}

struct AccountComparison: View {
  @ObservedObject var monitor: Monitor
  let accounts: [Account]
  let active: String
  let now: Date
  let choose: (QuotaTarget) -> Void
  @Environment(\.colorScheme) private var scheme
  private var options: DisplayOptions { monitor.options }
  private var periods: [TimeInterval] {
    [604800.0, 18000.0].filter { period in
      accounts.contains {
        $0.usage?.windows.contains { $0.duration == period && !$0.scoped } == true
      }
    }
  }

  var body: some View {
    let columns = periods
    VStack(spacing: 2) {
      HStack(spacing: 8) {
        Text("Accounts").fontWeight(.semibold)
        Spacer()
        ForEach(columns, id: \.self) { period in
          Text(period == 604800 ? "Weekly" : "5 hours").frame(width: 94, alignment: .trailing)
        }
      }.foregroundStyle(.secondary).padding(.horizontal, 6)
      ForEach(accounts) { account in
        let name = monitor.snapshot.nickname(account, options)
        HStack(spacing: 8) {
          Button {
            choose(QuotaTarget(account: account.id, label: ""))
          } label: {
            VStack(alignment: .leading, spacing: 1) {
              Text(name).font(.system(size: 12, weight: .semibold))
              if let plan = account.usage?.plan { Text(plan).foregroundStyle(.secondary) }
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
          }
          ForEach(columns, id: \.self) { period in
            if let limit = account.usage?.windows.first(where: {
              $0.duration == period && !$0.scoped
            }) {
              cell(account, limit).help(name + " · " + limit.displayName + " · Show history")
            } else {
              Text("—").foregroundStyle(.secondary).frame(width: 94)
            }
          }
        }.padding(.horizontal, 6).frame(height: 38)
          .background(
            .primary.opacity(account.id == active ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6)
          )
      }
    }.font(.system(size: 11)).buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 9)
  }

  private func cell(_ account: Account, _ limit: WindowLimit) -> some View {
    let fresh = account.fresh(now, options)
    let tint = Account.dialColor(account.provider, dark: scheme == .dark)
    let target = QuotaTarget(account: account.id, label: limit.label)
    let pins = options[pins: account.provider, connection: monitor.snapshot.connectionID]
    return Button {
      choose(target)
    } label: {
      VStack(spacing: 4) {
        HStack(spacing: 2) {
          Text(fresh ? (limit.reset == nil ? "—" : limit.countdown(now)) : "Cached")
            .foregroundStyle(fresh ? Color.secondary : Color.warning)
          Spacer(minLength: 0)
          if pins?.primary == target {
            Circle().fill(tint).frame(width: 5, height: 5).accessibilityLabel("Menu bar ring")
          }
          Text(options.remaining ? limit.remainingPercent : limit.percent)
            .fontWeight(.semibold).foregroundStyle(limit.critical(now) ? Color.critical : Color.primary)
        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        Meter(limit: limit, remaining: options.remaining, tint: tint, marker: nil)
      }.frame(width: 94, height: 36).contentShape(Rectangle())
    }
  }
}
