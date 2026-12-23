import Charts
import SwiftUI
import UserNotifications

struct CreditPreferences: View {
  @ObservedObject var monitor: Monitor
  @State private var key = ""
  @State private var message = ""
  @State private var denied = false

  var body: some View {
    Form {
      Section {
        Toggle("Discover OpenRouter via CLIProxyAPI", isOn: $monitor.creditSettings.router)
          .disabled(monitor.busy)
        if monitor.creditSettings.router {
          Text(monitor.routerStatus).font(.callout).foregroundStyle(.secondary)
        }
      } header: {
        Text("OpenRouter")
      } footer: {
        Text(
          "Checks enabled OpenAI-compatible OpenRouter keys via the v8 relay."
        )
      }
      Section {
        if monitor.credits.contains(where: { $0.provider == .eleven }) {
          Toggle("Monitor ElevenLabs", isOn: $monitor.creditSettings.eleven)
            .disabled(monitor.elevenBusy)
        }
        HStack {
          SecureField(
            "API key", text: $key,
            prompt: Text(
              monitor.creditSettings.eleven ? "Replace saved key" : "Enter ElevenLabs key")
          )
          .onChange(of: key) { _, _ in message = "" }
          if monitor.elevenBusy { ProgressView().controlSize(.small) }
          Button("Test & Save") {
            Task {
              do {
                try await monitor.saveEleven(key)
                key = ""
                message = "Connected to ElevenLabs"
              } catch {
                message = (error as? Failure)?.message ?? "Unable to reach ElevenLabs"
              }
            }
          }.disabled(key.isEmpty || monitor.elevenBusy)
        }.disabled(monitor.elevenBusy)
        if !message.isEmpty { Text(message).font(.callout) }
        Toggle("Include workspace usage by product", isOn: $monitor.creditSettings.analytics)
      } header: {
        HStack {
          Text("ElevenLabs")
          Spacer()
          Link(
            "Manage API keys ↗",
            destination: URL(string: "https://elevenlabs.io/app/developers/api-keys")!)
        }
      } footer: {
        Text(
          "Allow subscription read and, for product usage, analytics. Your key stays in Keychain and goes only to api.elevenlabs.io."
        )
      }
      Section {
        Toggle("Notify when balances run low", isOn: $monitor.creditSettings.alerts)
          .onChange(of: monitor.creditSettings.alerts) { _, enabled in
            if enabled {
              Task {
                denied =
                  (try? await UNUserNotificationCenter.current().requestAuthorization(options: [
                    .alert
                  ])) != true
                if denied { monitor.creditSettings.alerts = false }
              }
            }
          }
        if denied { Text("Allow QuotaBuoy notifications in System Settings.").font(.caption) }
        HStack {
          Text("OpenRouter (USD)")
          TextField("OpenRouter (USD)", value: $monitor.creditSettings.dollars, format: .number)
            .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 76)
            .onChange(of: monitor.creditSettings.dollars) { _, v in
              if v < 0 { monitor.creditSettings.dollars = 0 }
            }
          Spacer()
          Text("ElevenLabs (credits)")
          TextField("ElevenLabs (credits)", value: $monitor.creditSettings.credits, format: .number)
            .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 94)
            .onChange(of: monitor.creditSettings.credits) { _, v in
              if v < 0 { monitor.creditSettings.credits = 0 }
            }
        }
      } header: {
        Text("Low balance thresholds")
      } footer: {
        Text(
          "Warnings stay visible when collapsed. Alerts repeat only after recovery."
        )
      }
    }.formStyle(.grouped).disabled(monitor.demo).onDisappear { key = "" }
  }
}

private struct CreditMark: View {
  let provider: CreditProvider
  var body: some View {
    ProviderMark(provider: provider.rawValue.lowercased()).frame(width: 20, height: 20)
  }
}

struct CreditSection: View {
  @ObservedObject var monitor: Monitor
  let now: Date
  let open: (String) -> Void
  @AppStorage("creditsCollapsed") private var collapsed = false
  var body: some View {
    let rows = monitor.visibleCredits
    let low = rows.filter { $0.low(monitor.creditSettings) }
    let failed = rows.contains { $0.error != nil || $0.report?.remaining == nil }
    let alert = Color.warning
    if !rows.isEmpty {
      VStack(spacing: 0) {
        Button {
          collapsed.toggle()
        } label: {
          HStack {
            Text("Credits & balances").fontWeight(.semibold)
            Spacer()
            if !low.isEmpty {
              Label("\(low.count) low", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(alert)
            } else if failed || monitor.creditStorageError {
              Text(monitor.creditStorageError ? "History unavailable" : "Check connection")
                .foregroundStyle(alert)
            } else if collapsed {
              Text("\(rows.count) accounts")
            }
            Image(systemName: collapsed ? "chevron.right" : "chevron.down").font(.caption2)
          }.padding(.horizontal, 17).frame(height: 32).contentShape(Rectangle())
        }.foregroundStyle(.primary.opacity(0.8)).background(Color.primary.opacity(0.045))
        if !collapsed {
          ForEach(rows) { row in
            Button {
              open(row.id)
            } label: {
              HStack(spacing: 9) {
                CreditMark(provider: row.provider)
                VStack(alignment: .leading, spacing: 3) {
                  HStack(spacing: 4) {
                    Text(row.provider.rawValue).font(.system(size: 13, weight: .bold))
                    if rows.filter({ $0.provider == row.provider }).count > 1 {
                      Text("#" + row.id.prefix(4).uppercased()).font(.caption.monospaced())
                    }
                  }
                  Text(subtitle(row)).foregroundStyle(
                    row.error == nil ? Color.primary.opacity(0.72) : alert)
                }.lineLimit(1)
                Spacer(minLength: 0)
                if let fraction = row.report?.fraction {
                  CreditMeter(
                    provider: row.provider,
                    fraction: monitor.options.remaining ? 1 - fraction : fraction
                  ).frame(width: 65)
                }
                VStack(alignment: .trailing, spacing: 2) {
                  Text(row.report?.remaining.map(row.provider.amount) ?? "—")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(
                      row.low(monitor.creditSettings) ? alert : Color.primary)
                  Text(row.provider == .eleven ? "credits left" : "balance").foregroundStyle(
                    .secondary)
                }.fixedSize()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
              }.frame(height: 54).contentShape(Rectangle())
            }.overlay(alignment: .bottom) { Divider() }.padding(.horizontal, 17)
          }
        }
      }
    }
  }
  private func subtitle(_ row: CreditAccount) -> String {
    if row.error != nil { return row.report == nil ? "Unavailable" : "Cached · Check connection" }
    if row.provider == .router {
      return row.report?.remaining == nil ? "Key usage only" : "Prepaid · USD"
    }
    let value = row.report?.fraction.map {
      (monitor.options.remaining ? 1 - $0 : $0).formatted(
        .percent.precision(.fractionLength(0...1)))
        + (monitor.options.remaining ? " left" : " used")
    }
    let reset = row.report?.renewal.map {
      $0 <= now
        ? "Reset due"
        : Duration.seconds($0.timeIntervalSince(now)).formatted(
          .units(allowed: [.days, .hours, .minutes], width: .narrow, maximumUnitCount: 1))
    }
    return [value, reset].compactMap { $0 }.joined(separator: " · ")
  }
}

private struct CreditMeter: View {
  @Environment(\.colorScheme) private var scheme
  let provider: CreditProvider
  let fraction: Double
  var body: some View {
    GeometryReader { rect in
      Capsule().fill(Color.primary.opacity(0.14)).overlay(alignment: .leading) {
        Capsule().fill(provider.tint(dark: scheme == .dark)).frame(width: rect.size.width * fraction)
      }
    }.frame(height: 5).accessibilityHidden(true)
  }
}

extension CreditProvider {
  fileprivate func tint(dark: Bool) -> Color {
    Account.dialColor(rawValue.lowercased(), dark: dark)
  }
}

private struct CreditLine: View {
  let name: String
  let value: String
  init(_ name: String, value: String) {
    self.name = name
    self.value = value
  }
  var body: some View {
    HStack {
      Text(name).foregroundStyle(.secondary)
      Spacer()
      Text(value).fontWeight(.medium).monospacedDigit()
    }
  }
}

struct CreditDetail: View {
  @ObservedObject var monitor: Monitor
  let id: String
  let now: Date
  let close: () -> Void
  @Environment(\.colorScheme) private var scheme
  @Environment(\.openSettings) private var openSettings
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: close) { Label("All providers", systemImage: "chevron.left") }
          .keyboardShortcut(.leftArrow, modifiers: .command)
        Spacer()
        Button {
          monitor.settingsTab = .credits
          NSApp.activate()
          openSettings()
        } label: {
          Label("Settings", systemImage: "gearshape")
        }
      }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 42)
      Divider()
      if let row = monitor.visibleCredits.first(where: { $0.id == id }) {
        let height = max(200, min(540, (NSScreen.main?.visibleFrame.height ?? 800) - 165))
        ViewThatFits(in: .vertical) {
          content(row).fixedSize(horizontal: false, vertical: true)
          ScrollView { content(row) }.frame(height: height)
        }.frame(maxHeight: height)
      } else {
        Text("Account unavailable").padding()
      }
    }.frame(width: 382).fixedSize(horizontal: true, vertical: true)
  }
  private func content(_ row: CreditAccount) -> some View {
    let provider = row.provider
    let router = provider == .router
    let threshold = monitor.creditSettings.threshold(provider)
    return VStack(alignment: .leading, spacing: 10) {
      HStack {
        CreditMark(provider: provider)
        Text(provider.rawValue).font(.headline)
        if let tier = row.report?.tier { Text(tier).foregroundStyle(.secondary) }
        Spacer()
        if let date = row.fetched {
          Text("Checked " + date.formatted(date: .omitted, time: .shortened)).font(.caption)
            .foregroundStyle(.secondary)
        }
        Link(
          destination: URL(
            string: router
              ? "https://openrouter.ai/settings/credits" : "https://elevenlabs.io/app/subscription")!
        ) {
          Image(systemName: "arrow.up.right")
        }.accessibilityLabel("Open billing")
      }
      if let error = row.error {
        Label(
          (row.report == nil ? "" : "Cached · ") + error, systemImage: "exclamationmark.triangle"
        ).foregroundStyle(.warning)
      }
      if let report = row.report {
        if let value = report.remaining {
          HStack(alignment: .firstTextBaseline) {
            Text(provider.amount(value)).font(.title.bold())
            Text(router ? "USD available" : "credits left").foregroundStyle(.secondary)
          }
        }
        if let issue = report.issue { Text(issue).foregroundStyle(.secondary) }
        if let fraction = report.fraction {
          let value = monitor.options.remaining ? 1 - fraction : fraction
          CreditMeter(provider: provider, fraction: value)
          Text(
            value.formatted(.percent.precision(.fractionLength(0...1)))
              + (monitor.options.remaining ? " left" : " used")
          ).font(.caption).foregroundStyle(.secondary)
        }
        if let used = report.used {
          CreditLine(router ? "Account spend" : "Used this cycle", value: provider.amount(used))
        }
        if let total = report.allowance {
          CreditLine(
            router ? "Credits purchased" : "Cycle allowance", value: provider.amount(total))
        }
        if let reset = report.renewal {
          CreditLine("Next reset", value: reset.formatted(date: .abbreviated, time: .shortened))
        }
        if let cost = report.overage { CreditLine("Overage", value: cost) }
        if !report.keySpend.isEmpty {
          Divider()
          Text("This key · Account balance may be shared").font(.caption).foregroundStyle(
            .secondary)
          ForEach(["usage_daily", "usage_weekly", "usage_monthly", "usage"], id: \.self) { field in
            if let value = report.keySpend[field] {
              CreditLine(
                [
                  "usage_daily": "Today", "usage_weekly": "This week",
                  "usage_monthly": "This month",
                ][field] ?? "All time", value: dollars(value))
            }
          }
          if let value = report.keyRemaining {
            CreditLine("Key allowance left", value: dollars(value))
          }
        }
        if !report.products.isEmpty && (monitor.creditSettings.analytics || monitor.demo) {
          Divider()
          Text("Workspace credits · Last 7 days").font(.caption.bold())
          ForEach(report.products.keys.sorted(), id: \.self) { name in
            CreditLine(
              name.replacingOccurrences(of: "_", with: " ").capitalized,
              value: provider.amount(report.products[name] ?? 0))
          }
        }
      }
      if row.points.count > 1 {
        Divider()
        Text(router ? "Balance · USD" : "Credits remaining").font(.caption.bold())
        Chart(row.points, id: \.date) { point in
          LineMark(x: .value("Time", point.date), y: .value("Remaining", point.remaining))
            .foregroundStyle(provider.tint(dark: scheme == .dark))
        }.chartYScale(domain: .automatic(includesZero: false)).frame(height: 94)
        if let estimate = row.estimate(at: now) {
          Text("At recent pace, may run out " + estimate.formatted(.relative(presentation: .named)))
            .font(.callout)
        }
      }
      Divider()
      CreditLine(
        "Low balance threshold", value: provider.amount(threshold) + (router ? "" : " credits"))
    }.font(.callout).padding(16)
  }
}
