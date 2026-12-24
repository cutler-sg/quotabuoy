import CloudKit
import Combine
import CryptoKit
import SwiftUI

@MainActor final class MacPublisher: ObservableObject {
  #if PRODUCTION_MIRROR
    private static let defaultsKey = "phonePublication.production.v1"
  #else
    private static let defaultsKey = "phonePublication.v1"
  #endif
  private struct State: Codable {
    var publication = Publication()
    var scope: String?
    // Why sharing stopped without the user asking. Survives relaunch until it is resolved.
    var issue: String?
    var salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
  }
  @Published private var saved = State() {
    didSet {
      // Demo renders never start the publisher and must not replace the real state.
      if monitor != nil, let data = try? JSONEncoder().encode(saved) {
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
      }
    }
  }
  var publication: Publication { saved.publication }
  var issue: String? { saved.issue }
  @Published private(set) var status = "Off"
  @Published private(set) var competing: String?
  private weak var monitor: Monitor?
  private var task: Task<Void, Never>?
  private var generation = 0
  private var pending = false
  private var observers = Set<AnyCancellable>()
  private var hidden = ""
  private var replacing: String?
  func start(_ monitor: Monitor) {
    self.monitor = monitor
    if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
      let previous = try? JSONDecoder().decode(State.self, from: data)
    {
      saved = previous
      if !previous.publication.enabled {
        status = previous.issue ?? (previous.publication.owner == nil ? "Off" : "Paused")
      }
    }
    hidden = UserDefaults.standard.string(forKey: "hiddenProviders") ?? ""
    NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(
      on: RunLoop.main
    ).sink { [weak self] _ in
      guard let self else { return }
      let value = UserDefaults.standard.string(forKey: "hiddenProviders") ?? ""
      if hidden != value {
        hidden = value
        enqueue()
      }
    }.store(in: &observers)
    NotificationCenter.default.publisher(for: .CKAccountChanged).receive(on: RunLoop.main).sink {
      [weak self] _ in
      self?.recheck()
    }.store(in: &observers)
    enqueue()
  }
  // macOS also posts account changes when the same account refreshes. Publishing compares owners.
  private func recheck() {
    guard publication.enabled || publication.deleting else { return }
    generation += 1
    pending = true
    if let task { task.cancel() } else { enqueue() }
  }
  func dismissIssue() { saved.issue = nil }
  func demonstrateIssue() {
    saved.issue = "Apple Account changed. Turn sharing on again."
    status = saved.issue ?? "Off"
  }
  func enable(replace: Bool = false) {
    guard let monitor, !monitor.demo, let scope = monitor.connection?.scope, !publication.deleting
    else { return }
    replacing = replace ? competing : nil
    competing = nil
    saved.scope = scope
    saved.publication.enabled = true
    saved.issue = nil
    enqueue()
  }
  private func stop(_ reason: String) {
    pause(reason)
    saved.issue = reason
  }
  func pause(_ reason: String = "Paused · Shared readings expire 24 hours after measurement.") {
    generation += 1
    task?.cancel()
    pending = false
    replacing = nil
    saved.publication.enabled = false
    saved.issue = nil
    status = reason
  }
  func remove() {
    pause()
    saved.publication.deleting = true
    enqueue()
  }
  func enqueue() {
    guard let monitor, !monitor.demo, publication.enabled || publication.deleting else { return }
    if !publication.deleting && saved.scope != monitor.connection?.scope {
      stop("Connection changed. Enable sharing for the new connection.")
      return
    }
    pending = true
    guard task == nil else { return }
    task = Task {
      await drain()
      task = nil
      if pending { enqueue() }
    }
  }
  private func drain() async {
    var delay: TimeInterval = 5
    while pending && !Task.isCancelled {
      pending = false
      let token = generation
      let cloud = PrivateMirror()
      do {
        guard let monitor else { return }
        status = publication.deleting ? "Removal pending" : "Checking iCloud…"
        if publication.owner == nil {
          let owner = try await cloud.identity()
          guard token == generation else { return }
          saved.publication.owner = owner
        }
        let snapshot = monitor.snapshot
        if !publication.deleting
          && (snapshot.checked == nil || (snapshot.issue != nil && snapshot.accounts.isEmpty))
        {
          status = "Waiting for a successful proxy check"
          continue
        }
        let input =
          publication.deleting
          ? nil
          : snapshot.projected(
            source: publication.source, key: SymmetricKey(data: saved.salt),
            options: monitor.options, hidden: hidden, now: .now)
        let result = try await publication.publish(input, via: cloud, replacing: replacing) {
          self.generation == token && !Task.isCancelled
        }
        guard token == generation else { return }
        replacing = nil
        if publication.deleting {
          saved = State()
          status = "Shared readings removed"
          pending = false
        } else {
          saved.publication = result
          saved.issue = nil
          status = "Sharing with iPhone"
        }
        delay = 5
      } catch {
        guard token == generation else { return }
        let ck = error as? CKError
        switch error {
        case MirrorError.conflict:
          if publication.deleting {
            saved.publication.deleting = false
            pause("Another Mac owns the shared readings. Nothing removed.")
          } else {
            competing = cloud.fetchedSource
            stop("Another Mac is sharing. Replace it only if you want to switch sources.")
          }
        case MirrorError.removed:
          saved = State()
          stop("Shared data was removed. Enable sharing to start again.")
        case MirrorError.restricted where !publication.deleting,
          MirrorError.signedOut where !publication.deleting:
          // Keep the choice. The next reading or account change tries again for the same owner.
          let reason = "Sign in to iCloud on this Mac to keep sharing."
          saved.issue = reason
          status = reason
          return
        case MirrorError.changed, MirrorError.restricted, MirrorError.signedOut:
          if publication.deleting {
            pause("Removal pending. Return to the original Apple Account and retry.")
          } else {
            saved = State()
            stop("Apple Account changed. Turn sharing on again.")
          }
        case MirrorError.invalid, MirrorError.upgrade, MirrorError.overflow, is DecodingError:
          stop("Snapshot invalid, too large or incompatible. Check app versions.")
        default:
          if let ck,
            [
              .permissionFailure, .missingEntitlement, .badContainer, .quotaExceeded,
              .notAuthenticated, .invalidArguments,
            ].contains(ck.code)
          {
            stop("Check iCloud storage, sign-in and QuotaBuoy permissions.")
          } else {
            status =
              publication.deleting
              ? "Removal pending · Will retry" : "iCloud unavailable · Will retry"
            pending = true
            do { try await Task.sleep(for: .seconds(max(delay, ck?.retryAfterSeconds ?? 0))) } catch
            { return }
            delay = min(900, delay * 2)
          }
        }
      }
    }
  }
}
struct SharingNotice: View {
  @ObservedObject var publisher: MacPublisher
  let open: () -> Void
  var body: some View {
    if let issue = publisher.issue {
      HStack(spacing: 8) {
        Button(action: open) {
          HStack(spacing: 9) {
            Image(systemName: "exclamationmark.icloud").font(.system(size: 14)).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
              Text("iPhone sharing stopped").fontWeight(.semibold)
              Text(issue).foregroundStyle(.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
          }.contentShape(Rectangle())
        }.help("Open iCloud settings")
        Button(action: publisher.dismissIssue) {
          Image(systemName: "xmark").font(.caption.bold()).frame(width: 22, height: 24)
            .contentShape(Rectangle())
        }.accessibilityLabel("Dismiss sharing notice").help("Dismiss")
      }.foregroundStyle(.warning).padding(.leading, 17).padding(.trailing, 11)
        .padding(.vertical, 8).background(Color.warning.opacity(0.08))
    }
  }
}
struct CloudPreferences: View {
  @ObservedObject var publisher: MacPublisher
  @ObservedObject var monitor: Monitor
  @State private var replacing = false
  @State private var deleting = false
  var body: some View {
    Form {
      Section {
        Toggle(
          "Share quota readings with iPhone",
          isOn: Binding(
            get: { publisher.publication.enabled },
            set: { if $0 { publisher.enable() } else { publisher.pause() } })
        )
        .disabled(
          monitor.demo || monitor.connection == nil || publisher.publication.deleting
            || publisher.competing != nil)
        if monitor.connection == nil { Text("Connect CLIProxyAPI first.") }
        if publisher.competing != nil { Button("Use this Mac") { replacing = true } }
      } footer: {
        Text(
          "Store the latest providers, account nicknames, limits, percentages, reset dates, pins and display mode in private iCloud. Credentials, endpoints, emails, balances and history stay on this Mac."
        )
      }
      Section("Sync status") {
        if publisher.issue != nil {
          Label(publisher.status, systemImage: "exclamationmark.triangle").foregroundStyle(.warning)
        } else {
          Text(publisher.status)
        }
        if let date = publisher.publication.uploaded {
          LabeledContent("Last upload", value: date.formatted())
        }
        if publisher.publication.deleting {
          Button("Retry removal") { publisher.enqueue() }
        } else if publisher.publication.owner != nil && publisher.competing == nil {
          Button("Remove shared data…", role: .destructive) { deleting = true }
        }
      }
      Text(
        "Turn sharing off to pause uploads. Offline devices can retain readings for up to 24 hours after measurement."
      ).foregroundStyle(.secondary)
    }.formStyle(.grouped)
      .confirmationDialog("Replace the other Mac’s shared data?", isPresented: $replacing) {
        Button("Use this Mac", role: .destructive) { publisher.enable(replace: true) }
      }
      .confirmationDialog(
        "Remove this Mac’s readings from iCloud and stop sharing?", isPresented: $deleting
      ) {
        Button("Remove shared data", role: .destructive) { publisher.remove() }
      }
  }
}
