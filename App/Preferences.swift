import SwiftUI

struct Preferences: View {
  enum Tab { case general, pace, connection }
  @ObservedObject var monitor: Monitor
  @AppStorage("hiddenProviders") private var hidden = ""

  var body: some View {
    TabView(selection: $monitor.settingsTab) {
      general.tabItem { Label("General", systemImage: "gearshape") }.tag(Tab.general)
      pace.tabItem { Label("Pace & Alerts", systemImage: "bell") }.tag(Tab.pace)
      ConnectionView(monitor: monitor)
        .tabItem { Label("CLIProxyAPI", systemImage: "network") }.tag(Tab.connection)
    }.frame(width: 490, height: 466)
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
        LabeledContent("Menu bar preview") {
          DialStrip(
            dials: monitor.snapshot.menuDials(hidden: hidden), urgent: false, warning: false,
            remaining: monitor.options.remaining)
        }
        Picker("Show quota", selection: $monitor.options.remaining) {
          Text("Used").tag(false)
          Text("Remaining").tag(true)
        }.pickerStyle(.segmented)
        ForEach(monitor.snapshot.providers) { dial in
          Toggle(isOn: visible(dial.id)) {
            HStack(spacing: 9) {
              ProviderMark(provider: dial.id).frame(width: 18, height: 18)
              Text(dial.title)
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
        Text("All detected providers stay visible in the dropdown.")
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
  private var valid: Bool { (minutes ?? 0) >= RefreshInterval.minimum }
  var body: some View {
    LabeledContent {
      HStack(spacing: 6) {
        TextField("10", text: $draft).labelsHidden().frame(width: 55)
          .multilineTextAlignment(.trailing).textFieldStyle(.roundedBorder)
          .accessibilityLabel("Refresh interval in minutes")
        Stepper("Minutes") {
          if let minutes, minutes < Int.max {
            draft = String(max(RefreshInterval.minimum, minutes + 1))
          } else {
            draft = String(RefreshInterval.standard.minutes)
          }
        } onDecrement: {
          if let minutes, minutes > RefreshInterval.minimum { draft = String(minutes - 1) }
        }.labelsHidden()
        Text("min")
        Button("Apply") {
          if let minutes, valid { monitor.setRefreshInterval(RefreshInterval(minutes: minutes)) }
        }.disabled(!valid || minutes == monitor.interval.minutes).keyboardShortcut(.defaultAction)
      }
    } label: {
      Text("Refresh every")
      Text("Minimum 4 minutes · Default 10").foregroundStyle(valid ? Color.secondary : .orange)
    }.onAppear { draft = String(monitor.interval.minutes) }
  }
}
