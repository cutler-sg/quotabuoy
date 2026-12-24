import Combine
import SwiftUI
import UserNotifications

#if SHARED_QUOTAS
  import WidgetKit
#endif

@MainActor final class Monitor: ObservableObject {
  @Published var settingsTab = Preferences.Tab.general
  #if ICLOUD_MIRROR
    let publisher = MacPublisher()
    @Published var snapshot = Snapshot() { didSet { publisher.enqueue() } }
  #else
    @Published var snapshot = Snapshot()
  #endif
  @Published var busy = false
  @Published var credits: [CreditAccount] = []
  @Published var creditStorageError = false
  @Published var elevenBusy = false
  @Published var routerStatus = "Checks on the next proxy refresh"
  var elevenChecked: Date?
  @Published var creditSettings = CreditSettings.read() {
    didSet {
      guard !demo else { return }
      UserDefaults.standard.set(try? JSONEncoder().encode(creditSettings), forKey: "creditSettings")
    }
  }
  @Published fileprivate(set) var notices: [EarlyReset] = [] {
    didSet {
      if !demo {
        UserDefaults.standard.set(try? JSONEncoder().encode(notices), forKey: "earlyNotices")
      }
    }
  }

  func dismiss(_ event: EarlyReset) {
    notices.removeAll { $0 == event }
  }

  @Published private(set) var connection = Connection.current
  private static let intervalKey = "refreshMinutes"
  @Published private(set) var interval: RefreshInterval
  @Published var options = Storage.options {
    didSet {
      guard !demo, options != oldValue else { return }
      #if ICLOUD_MIRROR
        if options.aliases != oldValue.aliases || options.overviewPins != oldValue.overviewPins
          || options.remaining != oldValue.remaining || options.interval != oldValue.interval
        {
          publisher.enqueue()
        }
      #endif
      Storage.options = options
      #if SHARED_QUOTAS
        WidgetCenter.shared.reloadTimelines(ofKind: "QuotaBuoy")
      #endif
      if options.aliases != oldValue.aliases || options.leadHours != oldValue.leadHours
        || options.reminders != oldValue.reminders
      {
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
  var needsSetup: Bool {
    demo ? CommandLine.arguments.contains("--setup") : connection == nil
  }
  private var events = Set<AnyCancellable>()
  init() {
    demo =
      CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--render-demo")
    let saved = UserDefaults.standard.object(forKey: Self.intervalKey) as? Int
    interval = saved.map(RefreshInterval.init) ?? .standard
    snapshot =
      demo
      ? .example(at: .now) : connection.map { Storage.read().scoped(to: $0.scope) } ?? Snapshot()
    loadCredits()
    if CommandLine.arguments.contains("--render-demo") || CommandLine.arguments.contains("--status")
    {
      return
    }
    if !demo, let data = UserDefaults.standard.data(forKey: "earlyNotices") {
      notices = (try? JSONDecoder().decode([EarlyReset].self, from: data)) ?? []
    }
    Timer.publish(every: 30, on: .main, in: .common).autoconnect().sink { [weak self] _ in
      self?.tick()
    }.store(in: &events)
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).receive(
      on: RunLoop.main
    ).sink { [weak self] _ in self?.tick() }.store(in: &events)
    if !demo {
      options.interval = interval.seconds
      #if ICLOUD_MIRROR
        publisher.start(self)
      #endif
      Storage.options = options
      tick()
      if !busy, let connection, creditSettings.router,
        !credits.contains(where: { $0.provider == .router }),
        (snapshot.retry ?? .distantPast) <= Date.now
      {
        busy = true
        Task {
          defer { busy = false }
          let proxy = Proxy(connection: connection)
          do {
            _ = try await proxy.discover()
            await refreshRouter(proxy)
          } catch { routerStatus = "Unable to check proxy" }
        }
      }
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
    if !demo {
      expireCredits(at: now)
      refreshEleven()
    }
    if interval.isDue(snapshot, at: now) { refreshProxy() }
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
    if connection?.endpoint != candidate.endpoint { credits.removeAll { $0.provider == .router } }
    connection = candidate
    snapshot = snapshot.scoped(to: candidate.scope)
    Task { await update(proxy, switched: true) }
  }

  func refresh() {
    refreshEleven(force: true)
    refreshProxy()
  }

  private func refreshProxy() {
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
    await refreshRouter(proxy)
    if let date = await proxy.retry {
      updated.retry = date
      updated.issue = "Proxy rate limited"
    }
    var detected: [EarlyReset] = []
    do { (updated, detected) = try await History.shared.measured(updated) } catch {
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
    let fresh = detected.filter { !notices.contains($0) }
    let retained = notices.filter { old in
      Date.now.timeIntervalSince(old.date) < 86400 && !fresh.contains { $0.target == old.target }
    }
    if !fresh.isEmpty || notices != retained { notices = fresh + retained }
    for event in fresh {
      if let reading = updated.readings.first(where: { $0.target == event.target }) {
        Task {
          await Alerts.notify(
            event, reading: reading, title: updated.title(reading.account, options))
        }
      }
    }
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
      for row in WidgetNavigation.monitor.visibleCredits {
        print(
          row.provider.rawValue, row.error ?? row.report?.issue ?? "ok",
          row.report?.remaining.map(row.provider.amount) ?? "—")
      }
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
    if CommandLine.arguments.contains("--early"),
      let reading = monitor.snapshot.readings.first
    {
      monitor.snapshot.accounts[0].usage?.windows[0] = WindowLimit(
        label: reading.limit.label, used: 12, reset: reading.limit.reset)
      monitor.notices = [
        EarlyReset(
          target: reading.target, date: .now.addingTimeInterval(-600), before: 78, after: 3)
      ]
    }
    if CommandLine.arguments.contains("--normal") {
      for i in monitor.snapshot.accounts.indices {
        monitor.snapshot.accounts[i].usage?.grants = []
      }
    }
    if CommandLine.arguments.contains("--setup") {
      monitor.snapshot = Snapshot()
      monitor.credits = []
    }
    if CommandLine.arguments.contains("--spend"),
      let i = monitor.snapshot.accounts.firstIndex(where: { $0.provider == "claude" })
    {
      monitor.snapshot.accounts[i].usage?.windows[0] = WindowLimit(
        label: "Weekly", used: 100, reset: .now + 90000)
      monitor.snapshot.accounts[i].usage?.extraSpend = ExtraSpend(
        1233, cap: 3000, currency: "SGD", status: "Out of credits")
    }
    if CommandLine.arguments.contains("--single") {
      monitor.snapshot.accounts = [monitor.snapshot.accounts[3]]
      monitor.credits.removeLast()
    }
    if CommandLine.arguments.contains("--due") {
      for i in monitor.snapshot.accounts.indices {
        monitor.snapshot.accounts[i].usage?.windows[0] = WindowLimit(
          label: "Weekly", used: 96, reset: .now - 60)
      }
    }
    if CommandLine.arguments.contains("--offline") {
      monitor.snapshot.issue = "Cannot reach proxy"
      for i in monitor.snapshot.accounts.indices {
        monitor.snapshot.accounts[i].issue = "Discovery failed"
        monitor.snapshot.accounts[i].fetched = .now - 90000 + 7200
      }
      if CommandLine.arguments.contains("--empty") { monitor.snapshot.accounts = [] }
    }
    #if ICLOUD_MIRROR
      if CommandLine.arguments.contains("--unshared") { monitor.publisher.demonstrateIssue() }
    #endif
    if CommandLine.arguments.contains("--accounts") {
      monitor.options = DisplayOptions()
      var rows = Snapshot.example(at: .now).accounts
      rows.append(
        Account(
          id: "aa82", provider: "codex",
          usage: Usage(
            windows: [WindowLimit(label: "Weekly", used: 12, reset: Date.now + 120000)],
            plan: "Plus"), fetched: .now))
      for (row, name) in zip(rows, ["Work", "Personal", "Studio", "Personal"]) {
        monitor.options[alias: row, connection: nil] = name
        monitor.options[collapsed: row.provider, connection: nil] = CommandLine.arguments.contains(
          "--compact")
      }
      monitor.snapshot.accounts =
        rows
        + Snapshot.dashboardExample(at: .now).accounts.filter {
          !["claude", "codex"].contains($0.provider)
        }
    }
    if CommandLine.arguments.contains("--stress") {
      func row(_ id: String, _ provider: String, _ used: [Double], _ plan: String?) -> Account {
        Account(
          id: id, provider: provider,
          usage: Usage(
            windows: used.enumerated().map {
              WindowLimit(
                label: $0.offset == 0 ? "Weekly" : "Five Hour Limit \($0.offset)", used: $0.element,
                reset: $0.offset == 1 ? nil : .now + 40)
            }, plan: plan), fetched: .now)
      }
      let failed = Account(id: "s8", provider: "devin", usage: nil, issue: "Sign in again")
      let rows = [
        row("s1", "claude", [99.96, 137.4], "Enterprise Premium Annual"), row("s2", "claude", [0], nil),
        row("s3", "claude", [100], "Max"), row("s4", "codex", [100, 100], "Business Premium Annual"),
        row("s5", "gemini", [], "Free"), row("s6", "openai-compatibility", [50], nil),
        row("s7", "some-very-long-provider-name", [0.04], "A plan name that never seems to end"),
        failed,
      ]
      monitor.options = DisplayOptions()
      monitor.options[alias: rows[0], connection: nil] = "Research Engineering"
      monitor.options[alias: rows[3], connection: nil] = "Research Engineering"
      monitor.snapshot = Snapshot(accounts: rows, checked: .now)
    }
    let editPins = CommandLine.arguments.contains("--edit-pins")
    if editPins || CommandLine.arguments.contains("--paired") {
      let targets = monitor.snapshot.readings.filter { $0.account.provider == "antigravity" }
      if targets.count >= 2 {
        monitor.options[pins: "antigravity", connection: nil] = OverviewPins(
          targets[0].target, targets[1].target)
      }
    }
    for scheme in [ColorScheme.light, .dark] {
      let content = VStack(spacing: 6) {
        MenuLabel(monitor: monitor).padding(.vertical, 5)
        Divider()
        Panel(
          monitor: monitor, now: .now,
          provider: editPins
            ? "antigravity" : CommandLine.arguments.contains("--detail") ? "claude" : nil,
          creditID: CommandLine.arguments.contains("--eleven")
            ? "demo-eleven" : CommandLine.arguments.contains("--router") ? "demo-router" : nil,
          timeline: CommandLine.arguments.contains("--resets"))
      }
      .background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.97))
      .environment(\.colorScheme, scheme)
      let bitmap: NSBitmapImageRep
      #if ICLOUD_MIRROR
        if CommandLine.arguments.contains("--edit-cloud") {
          monitor.settingsTab = .cloud
          bitmap = capture(Preferences(monitor: monitor), scheme)
          guard let png = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
          do { try png.write(to: URL(fileURLWithPath: "demo-\(scheme).png")) } catch { exit(1) }
          continue
        }
      #endif
      if let tab = [
        "accounts": Preferences.Tab.accounts, "general": .general, "pace": .pace,
        "connection": .connection, "credits": .credits,
      ].first(where: { CommandLine.arguments.contains("--settings-" + $0.key) }) {
        monitor.settingsTab = tab.value
        bitmap = capture(Preferences(monitor: monitor), scheme)
      } else if CommandLine.arguments.contains("--edit-credits") {
        bitmap = capture(CreditPreferences(monitor: monitor).frame(width: 510, height: 535), scheme)
      } else if CommandLine.arguments.contains("--edit-alerts") {
        bitmap = capture(Preferences(monitor: monitor).pace.frame(width: 490, height: 420), scheme)
      } else if CommandLine.arguments.contains("--edit-dials") {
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

@MainActor
final class WidgetNavigation: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
  static let monitor = Monitor()
  private var window: NSWindow?
  func applicationWillFinishLaunching(_ notification: Notification) {
    UNUserNotificationCenter.current().delegate = self
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    [.banner, .list, .sound]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    let info = response.notification.request.content.userInfo
    guard response.actionIdentifier == UNNotificationDefaultActionIdentifier,
      let id = info["target"] as? String, let date = info["date"] as? Double
    else { return }
    await MainActor.run {
      guard let reading = Self.monitor.snapshot.readings.first(where: { $0.id == id }) else {
        show(nil, days: 0)
        return
      }
      if let event = Self.monitor.notices.first(where: {
        $0.target == reading.target && $0.date.timeIntervalSince1970 == date
      }) {
        Self.monitor.dismiss(event)
      }
      let age = Date.now.timeIntervalSince1970 - date
      show(reading, days: age < 5 * 86400 ? 7 : age < 28 * 86400 ? 30 : 90)
    }
  }

  func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first else { return }
    show(Self.monitor.snapshot.readings.first { $0.detailURL == url }, days: 0)
  }

  // A widget or alert can outlive its reading. Fall back to the overview.
  private func show(_ reading: Reading?, days: Int) {
    let view = TimelineView(.periodic(from: .now, by: 30)) { _ in
      Panel(
        monitor: Self.monitor, now: .now, provider: reading?.account.provider,
        target: reading?.target, historyDays: days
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
    NSApp.activate()
  }
}
