import Combine
import SwiftUI

#if SHARED_QUOTAS
  import WidgetKit
#endif

@MainActor final class Monitor: ObservableObject {
  @Published var settingsTab = Preferences.Tab.general
  @Published var snapshot = Snapshot()
  @Published var busy = false
  @Published private(set) var connection = Connection.current
  private static let intervalKey = "refreshMinutes"
  @Published private(set) var interval: RefreshInterval
  @Published var options = Storage.options {
    didSet {
      guard !demo, options != oldValue else { return }
      Storage.options = options
      #if SHARED_QUOTAS
        WidgetCenter.shared.reloadTimelines(ofKind: "QuotaBuoy")
      #endif
      if options.leadHours != oldValue.leadHours || options.reminders != oldValue.reminders {
        scheduleAlerts()
      }
    }
  }
  private var alertTask: Task<Void, Never>?
  private func scheduleAlerts() {
    alertTask?.cancel()
    alertTask = Task { [snapshot, options] in await Alerts.sync(snapshot, options: options) }
  }
  let demo: Bool
  private var events = Set<AnyCancellable>()
  init() {
    demo =
      CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--render-demo")
    let saved = UserDefaults.standard.object(forKey: Self.intervalKey) as? Int
    interval = saved.map(RefreshInterval.init) ?? .standard
    snapshot =
      demo
      ? .example(at: .now) : connection.map { Storage.read().scoped(to: $0.scope) } ?? Snapshot()
    if CommandLine.arguments.contains("--render-demo") || CommandLine.arguments.contains("--status")
    {
      return
    }
    Timer.publish(every: 30, on: .main, in: .common).autoconnect().sink { [weak self] _ in
      self?.tick()
    }.store(in: &events)
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).receive(
      on: RunLoop.main
    ).sink { [weak self] _ in self?.tick() }.store(in: &events)
    if !demo {
      options.interval = interval.seconds
      Storage.options = options
      tick()
    }
  }

  func setRefreshInterval(_ value: RefreshInterval) {
    interval = value
    options.interval = value.seconds
    if !demo { UserDefaults.standard.set(value.minutes, forKey: Self.intervalKey) }
    tick()
  }

  func tick() {
    let now = Date()
    let valid = snapshot.valid(at: now)
    if valid != snapshot { snapshot = valid }
    if interval.isDue(snapshot, at: now) { refresh() }
  }
  func connect(_ candidate: Connection, key: String?) async throws {
    guard !busy, !demo else { throw Failure(message: "Wait for the current refresh to finish.") }
    if connection?.endpoint == candidate.endpoint, let retry = snapshot.retry, retry > .now {
      throw Failure(
        message: "Proxy rate limited. Try again at "
          + retry.formatted(date: .omitted, time: .shortened))
    }
    busy = true
    let proxy = Proxy(connection: candidate)
    do { try await proxy.verifyAndSave(key: key) } catch {
      busy = false
      throw error
    }
    candidate.activate()
    connection = candidate
    snapshot = snapshot.scoped(to: candidate.scope)
    Task { await update(proxy, switched: true) }
  }

  func refresh() {
    guard !busy, (snapshot.retry ?? .distantPast) <= Date() else { return }
    if demo {
      snapshot = .example(at: .now)
      return
    }
    guard let connection else { return }
    busy = true
    Task { await update(Proxy(connection: connection), switched: false) }
  }

  private func update(_ proxy: Proxy, switched: Bool) async {
    var updated = await snapshot.refreshed(using: proxy)
    if let date = await proxy.retry {
      updated.retry = date
      updated.issue = "Proxy rate limited"
    }
    do { updated = try await History.shared.measured(updated) } catch {
      updated.issue = updated.issue ?? "History unavailable"
    }
    do {
      try Storage.write(updated)
      #if SHARED_QUOTAS
        if switched || snapshot.changedContent(from: updated) {
          WidgetCenter.shared.reloadTimelines(ofKind: "QuotaBuoy")
        }
      #endif
    } catch {
      updated.issue = updated.issue ?? "Unable to save snapshot"
    }
    snapshot = updated
    busy = false
    scheduleAlerts()
  }
}

@main struct QuotaBuoy: App {
  @NSApplicationDelegateAdaptor(WidgetNavigation.self) private var navigation
  @StateObject private var monitor = WidgetNavigation.monitor
  init() {
    if CommandLine.arguments.contains("--render-demo") { Self.render(Monitor()) }
    if CommandLine.arguments.contains("--status") {
      let snapshot = Storage.read()
      for account in snapshot.accounts {
        let grants = account.usage?.grants ?? []
        print(
          account.title, account.issue ?? "ok", account.usage?.windows.count ?? 0, "windows",
          account.usage?.grantIssue ?? "", grants.reduce(0) { $0 + $1.count }, "resets",
          grants.compactMap(\.expires).map { $0.formatted() })
      }
      #if SHARED_QUOTAS
        WidgetCenter.shared.getCurrentConfigurations { result in
          switch result {
          case .success(let widgets):
            print("Active widgets", widgets.map { String(describing: $0.family) })
            exit(0)
          case .failure:
            print("Widget lookup failed")
            exit(1)
          }
        }
      #else
        exit(0)
      #endif
    }
  }
  var body: some Scene {
    MenuBarExtra {
      TimelineView(.periodic(from: .now, by: 30)) { _ in
        Panel(monitor: monitor, now: .now)
      }
    } label: {
      MenuLabel(monitor: monitor)
    }.menuBarExtraStyle(.window)
    Settings { Preferences(monitor: monitor) }
  }

  private static func render(_ monitor: Monitor) {
    if CommandLine.arguments.contains("--dashboard") {
      let now = Date()
      monitor.snapshot = .dashboardExample(at: now)
      if CommandLine.arguments.contains("--forecast"),
        let i = monitor.snapshot.accounts.firstIndex(where: { $0.provider == "claude" })
      {
        let reset = now.addingTimeInterval(345600)
        monitor.snapshot.accounts[i].usage?.windows[0] = WindowLimit(
          label: "Weekly", used: 64, reset: reset,
          pace: Pace(observed: 172800, consumed: 36, exhaustion: now.addingTimeInterval(172800)))
      }
    }
    for scheme in [ColorScheme.light, .dark] {
      let content = VStack(spacing: 6) {
        MenuLabel(monitor: monitor).padding(.vertical, 5)
        Divider()
        Panel(
          monitor: monitor, now: .now,
          provider: CommandLine.arguments.contains("--detail") ? "claude" : nil,
          timeline: CommandLine.arguments.contains("--resets"))
      }
      .background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.97))
      .environment(\.colorScheme, scheme)
      let bitmap: NSBitmapImageRep
      if CommandLine.arguments.contains("--edit-dials") {
        bitmap = capture(
          Preferences(monitor: monitor).general.frame(width: 490, height: 420), scheme)
      } else {
        bitmap = capture(content, scheme)
      }
      guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
      do { try png.write(to: URL(fileURLWithPath: "demo-\(scheme).png")) } catch { exit(1) }
    }
    exit(0)
  }

  // Native controls such as the segmented range picker require an AppKit backing view.
  private static func capture(_ content: some View, _ scheme: ColorScheme) -> NSBitmapImageRep {
    let host = NSHostingView(rootView: content.environment(\.colorScheme, scheme))
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: host.fittingSize),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(1) }
    host.cacheDisplay(in: host.bounds, to: bitmap)
    return bitmap
  }
}

@MainActor final class WidgetNavigation: NSObject, NSApplicationDelegate {
  static let monitor = Monitor()
  private var window: NSWindow?
  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first,
      let reading = Self.monitor.snapshot.readings.first(where: { $0.detailURL == url })
    else { return }
    let view = TimelineView(.periodic(from: .now, by: 30)) { _ in
      Panel(
        monitor: Self.monitor, now: .now, provider: reading.account.provider, target: reading.target
      )
    }
    let panel =
      window
      ?? NSWindow(
        contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = "QuotaBuoy"
    panel.isReleasedWhenClosed = false
    let host = NSHostingView(rootView: view)
    panel.contentView = host
    panel.setContentSize(host.fittingSize)
    if window == nil { panel.center() }
    window = panel
    panel.makeKeyAndOrderFront(nil)
    application.activate()
  }
}
