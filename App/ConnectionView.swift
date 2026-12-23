import SwiftUI

struct ConnectionView: View {
  @ObservedObject var monitor: Monitor
  @State private var saved = false
  @State private var address = ""
  @State private var secret = ""
  @State private var message: String?
  @State private var testing = false

  private var canReuse: Bool {
    guard let current = monitor.connection else { return false }
    return (try? Endpoint(address)) == current.endpoint
  }

  var body: some View {
    Form {
      Section {
        TextField("Endpoint URL", text: $address, prompt: Text("https://proxy.example.com"))
          .onChange(of: address) {
            secret = ""
            message = nil
            if address != monitor.connection?.endpoint.address { saved = false }
          }
        SecureField(
          "Management key", text: $secret,
          prompt: Text(canReuse ? "Leave blank to keep the current key" : "Enter management key")
        )
        .onChange(of: secret) { _, value in
          if !value.isEmpty { saved = false }
          message = nil
        }
      } header: {
        Text("CLIProxyAPI connection")
      } footer: {
        Text(verbatim: "Use HTTPS or a local address like http://127.0.0.1:8317.")
      }.disabled(testing || monitor.demo)
      Section {
        Label(
          "QuotaBuoy tests account discovery before saving your management key in Keychain.",
          systemImage: "lock"
        )
        .fixedSize(horizontal: false, vertical: true)
        HStack {
          if !monitor.demo, let original = Connection.builtIn, monitor.connection != original {
            Button("Restore original") { submit(original) }
              .help("Test and restore the built-in proxy and its original Keychain item")
              .disabled(monitor.busy || testing)
          }
          Spacer()
          if testing { ProgressView().controlSize(.small) }
          Button("Revert") { reset() }.disabled(testing || monitor.demo)
          Button("Test & Save") { submit() }.keyboardShortcut(.defaultAction)
            .disabled(monitor.busy || testing || address.isEmpty || monitor.demo)
        }
      } footer: {
        if let message {
          Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.warning)
        } else if saved {
          Label("Connection verified and saved", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.green)
        } else if monitor.demo {
          Text("Demo mode · Connection changes are disabled.")
        }
      }
    }.formStyle(.grouped)
      .onAppear { reset() }
      .onDisappear { secret = "" }
  }

  private func reset() {
    address =
      monitor.demo ? "https://proxy.example.com" : monitor.connection?.endpoint.address ?? ""
    secret = ""
    message = nil
    saved = false
  }

  private func submit(_ original: Connection? = nil) {
    do {
      let (target, key) =
        try original.map { ($0, nil as String?) }
        ?? Connection.candidate(current: monitor.connection, address: address, key: secret)
      saved = false
      testing = true
      message = nil
      Task {
        defer { testing = false }
        do {
          try await monitor.connect(target, key: key)
          secret = ""
          address = target.endpoint.address
          saved = true
        } catch {
          message =
            (error as? Failure)?.message ?? "Cannot reach CLIProxyAPI. Check the URL and network."
        }
      }
    } catch {
      message = (error as? Failure)?.message ?? "Check the URL and key."
    }
  }
}
