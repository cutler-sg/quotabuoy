import SwiftUI
import UserNotifications

struct Preferences: View {
  enum Tab { case general, accounts, pace, connection, credits, cloud }
  @ObservedObject var monitor: Monitor
  @AppStorage(Alerts.earlyKey) private var earlyAlerts = false
  @AppStorage("showExtraSpend") private var showExtraSpend = true
  @State private var denied = false
  @AppStorage("hiddenProviders") private var hidden = ""

  var body: some View {
    TabView(selection: $monitor.settingsTab) {
      general.tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
      accounts.tabItem { Label("Accounts", systemImage: "person.2") }.tag(Tab.accounts)
      pace.tabItem { Label("Pace & Alerts", systemImage: "bell") }.tag(Tab.pace)
      ConnectionView(monitor: monitor)
        .tabItem { Label("CLIProxyAPI", systemImage: "network") }.tag(Tab.connection)
      CreditPreferences(monitor: monitor).tabItem { Label("Credits", systemImage: "creditcard") }
        .tag(Tab.credits)
      #if ICLOUD_MIRROR
        CloudPreferences(publisher: monitor.publisher, monitor: monitor)
          .tabItem { Label("iCloud", systemImage: "icloud") }.tag(Tab.cloud)
      #endif
    }.frame(width: 560, height: 552)
  }

  var pace: some View {
    Form {
      Section {
        Toggle("Show time markers", isOn: $monitor.options.markers)
        Toggle("Show exhaustion estimates", isOn: $monitor.options.estimates)
      } header: {
        Text("Quota pace")
      } footer: {
        Text(
          "The tick marks time used or remaining in each window. Estimates pause after a reset, a gap or a failed check."
        )
      }
      Section {
        Toggle("Notify on possible early resets", isOn: $earlyAlerts)
          .disabled(monitor.demo)
          .onChange(of: earlyAlerts) { _, enabled in
            guard enabled else { return }
            Task {
              let allowed = try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert])
              denied = allowed != true
              if denied { earlyAlerts = false }
            }
          }
      } header: {
        Text("Early resets")
      } footer: {
        Text(
          denied
            ? "Allow notifications for QuotaBuoy in System Settings."
            : "Usage drops can also be provider corrections. The overview shows them even when alerts are off."
        )
      }
      Section {
        Toggle("Notify before manual resets expire", isOn: $monitor.options.reminders)
        Picker("Notice period", selection: $monitor.options.leadHours) {
          ForEach([6, 12, 24, 48], id: \.self) { Text("\($0)h").tag($0) }
        }.pickerStyle(.segmented).disabled(!monitor.options.reminders)
      } header: {
        Text("Manual resets")
      } footer: {
        Text("QuotaBuoy never spends a reset. Regular quota refills do not trigger notifications.")
      }
    }.formStyle(.grouped)
  }

  var general: some View {
    Form {
      Section("Automatic refresh") {
        RefreshEditor(monitor: monitor)
      }
      Section {
        Toggle("Show extra spending", isOn: $showExtraSpend)
      } header: {
        Text("Display")
      } footer: {
        Text("Reported spending appears under exhausted quotas and in account details.")
      }
      Section {
        LabeledContent("Menu bar preview") {
          DialStrip(
            dials: monitor.snapshot.menuDials(hidden: hidden, options: monitor.options),
            urgent: false, warning: false,
            remaining: monitor.options.remaining)
        }
        Picker("Show quota", selection: $monitor.options.remaining) {
          Text("Used").tag(false)
          Text("Remaining").tag(true)
        }.pickerStyle(.segmented)
        ForEach(monitor.snapshot.providers(options: monitor.options)) { dial in
          Toggle(isOn: visible(dial.id)) {
            HStack(spacing: 9) {
              ProviderMark(provider: dial.id).frame(width: 18, height: 18)
              VStack(alignment: .leading, spacing: 2) {
                Text(dial.title)
                if let reading = dial.primary {
                  let snapshot = monitor.snapshot
                  let multiple = snapshot.accounts.filter { $0.provider == dial.id }.count > 1
                  Text(
                    (multiple ? snapshot.nickname(reading.account, monitor.options) + " · " : "")
                      + reading.limit.displayName
                  )
                  .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if dial.pins != nil {
                  Text("Pin unavailable").foregroundStyle(.warning)
                }
              }
              Spacer()
              Dial(
                provider: dial.id,
                fraction: dial.peak?.fillFraction(remaining: monitor.options.remaining))
            }
          }.toggleStyle(.switch)
        }
      } header: {
        HStack {
          Text("Menu bar dials")
          Spacer()
          Button("Show all") { hidden = "" }.buttonStyle(.link).disabled(hidden.isEmpty)
        }
      } footer: {
        Text(
          "Hiding a dial keeps the provider in the dropdown. A hollow circle marks the automatic choice. The first pin controls the ring and the second stays in the overview."
        )
      }
    }.formStyle(.grouped)
  }

  private func visible(_ id: String) -> Binding<Bool> {
    Binding {
      !hidden.split(separator: ",").contains(Substring(id))
    } set: { show in
      var excluded = Set(hidden.split(separator: ",").map(String.init))
      if show { excluded.remove(id) } else { excluded.insert(id) }
      hidden = excluded.sorted().joined(separator: ",")
    }
  }
}

private struct RefreshEditor: View {
  @ObservedObject var monitor: Monitor
  @State private var draft = ""
  private var minutes: Int? { Int(draft) }
  private var valid: Bool {
    (RefreshInterval.minimum...RefreshInterval.maximum).contains(minutes ?? 0)
  }
  var body: some View {
    LabeledContent {
      HStack(spacing: 6) {
        TextField("10", text: $draft).labelsHidden().frame(width: 55)
          .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
          .accessibilityLabel("Refresh interval in minutes")
        Stepper("Minutes") {
          if let minutes, minutes < Int.max {
            draft = String(RefreshInterval(minutes: minutes + 1).minutes)
          } else {
            draft = String(RefreshInterval.standard.minutes)
          }
        } onDecrement: {
          if let minutes, minutes > RefreshInterval.minimum { draft = String(RefreshInterval(minutes: minutes - 1).minutes) }
        }.labelsHidden()
        Text("min")
        Button("Apply") {
          if let minutes, valid { monitor.setRefreshInterval(RefreshInterval(minutes: minutes)) }
        }.disabled(!valid || minutes == monitor.interval.minutes).keyboardShortcut(.defaultAction)
      }
    } label: {
      Text("Refresh every")
      Text("4 minutes to 12 hours · Default 10").foregroundStyle(valid ? Color.secondary : .warning)
    }.onAppear { draft = String(monitor.interval.minutes) }
  }
}

extension Preferences {
  var accounts: some View {
    let snapshot = monitor.snapshot
    return Form {
      if snapshot.accounts.isEmpty {
        ContentUnavailableView(
          "No accounts yet", systemImage: "person.2",
          description: Text("Connect CLIProxyAPI to find accounts."))
        Button("Open CLIProxyAPI settings") { monitor.settingsTab = .connection }
      } else {
        Text(
          "Nicknames appear in alerts, widgets and on devices you share with. Leave a name blank to use the account code."
        )
        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        ForEach(snapshot.providers(options: monitor.options)) { dial in
          let peers = snapshot.accounts.filter { $0.provider == dial.id }
          Section {
            if peers.count > 1 {
              Toggle(
                "Expand in overview",
                isOn: Binding(
                  get: { !monitor.options[collapsed: dial.id, connection: snapshot.connectionID] },
                  set: {
                    monitor.options[collapsed: dial.id, connection: snapshot.connectionID] = !$0
                  }))
            }
            ForEach(peers) { account in
              AliasEditor(monitor: monitor, account: account, peers: peers)
            }
          } header: {
            HStack {
              ProviderMark(provider: dial.id).frame(width: 17, height: 17)
              Text(dial.title)
            }
          }
        }
      }
    }.formStyle(.grouped).id(snapshot.connectionID)
  }
}

private struct AliasEditor: View {
  @ObservedObject var monitor: Monitor
  let account: Account
  let peers: [Account]
  @State private var draft: String?
  private var connection: String? { monitor.snapshot.connectionID }
  private var saved: String { monitor.options[alias: account, connection: connection] ?? "" }
  private var value: String { (draft ?? saved).trimmingCharacters(in: .whitespacesAndNewlines) }
  private var problem: String? {
    if value.isEmpty { return nil }
    if !AccountAlias.valid(value) {
      return "Use up to 20 letters, digits, spaces, hyphens or underscores."
    }
    if peers.contains(where: {
      $0.id != account.id
        && monitor.options[alias: $0, connection: connection]?.caseInsensitiveCompare(value)
          == .orderedSame
    }) {
      return "Choose a different nickname for each \(account.title) account."
    }
    return nil
  }
  private func save() {
    guard problem == nil else { return }
    monitor.options[alias: account, connection: connection] = value.isEmpty ? nil : value
    draft = nil
  }
  var body: some View {
    let code = monitor.snapshot.accountCode(account)
    VStack(alignment: .leading) {
      HStack {
        VStack(alignment: .leading) {
          Text(code).monospaced()
          let limit = account.usage?.chartWindow(selected: nil)
          Text(
            [account.usage?.plan, limit.map { $0.displayName + " · " + $0.percent + " used" }]
              .compactMap { $0 }.joined(separator: " · ")
          ).font(.caption).foregroundStyle(.secondary)
        }
        Spacer()
        TextField(
          "Nickname", text: Binding(get: { draft ?? saved }, set: { draft = $0 }),
          prompt: Text("Nickname")
        ).labelsHidden().textFieldStyle(.roundedBorder)
          .frame(width: 175).accessibilityLabel("\(account.title) \(code) nickname").onSubmit(save)
        Button("Save", action: save).disabled(value == saved || problem != nil)
      }
      if let problem { Text(problem).font(.caption).foregroundStyle(.warning) }
    }
  }
}
