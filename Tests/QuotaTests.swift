import CryptoKit
import Foundation
import Testing

@testable import QuotaCore

let now = Date(timeIntervalSince1970: 1_700_000_000)
func data(_ string: String) -> Data { Data(string.utf8) }

@Test func discovery() throws {
  let files = try Decode.credentials(
    data(
      #"{"files":[{"provider":"Claude","auth_index":"a"},{"type":"claude","auth_index":"b"},{"provider":"claude","auth_index":"b"},{"provider":"other","auth_index":"c"},{"disabled":true}]}"#
    ))
  #expect(files.map(\.provider) == ["claude", "claude", "other"])
  #expect(Set(files.map(\.id)).count == 3)
}

@Test func claude() throws {
  let usage = try Decode.envelope(
    data(
      #"{"status_code":200,"body":{"limits":[{"kind":"session","percent":0,"resets_at":"2026-04-20T11:00:00.123Z"},{"kind":"weekly_scoped","scope":{"model":{"display_name":"Fable"}},"percent":98},{"kind":"new_kind","percent":11},{"kind":"weekly_all"}]}}"#
    ), provider: "claude", now: now)
  #expect(usage.windows.map(\.used) == [0, 98, 11])
  #expect(usage.windows.first?.reset != nil)
  #expect(usage.windows[1].label == "Weekly · Fable")
  let snapshot = Snapshot(accounts: [Account(id: "a", provider: "claude", usage: usage)])
  #expect(snapshot.providers.first?.peak?.used == 98)
  #expect(snapshot.windows.map(\.used).max() == 98)
  let legacy = Decode.claude([
    "seven_day": ["utilization": 12, "resets_at": "2026-12-01T00:00:00Z"]
  ])
  #expect(legacy.windows.first?.reset != nil)
}

@Test func codex() throws {
  let usage = try Decode.envelope(
    data(
      #"{"status_code":200,"body":"{\"rate_limit\":{\"primary_window\":{\"used_percent\":0,\"reset_after_seconds\":17},\"secondary_window\":null},\"code_review_rate_limit\":{\"primary_window\":{\"used_percent\":24}},\"additional_rate_limits\":[{\"limit_name\":\"Spark\",\"rate_limit\":{\"secondary_window\":{\"used_percent\":42,\"reset_at\":1700000020}}}],\"plan_type\":\"prolite\"}"}"#
    ), provider: "codex", now: now)
  #expect(usage.windows.map(\.used) == [0, 24, 42])
  #expect(usage.windows.first?.reset == now.addingTimeInterval(17))
  #expect(usage.windows.last?.reset == now.addingTimeInterval(20))
  #expect(usage.plan == "Pro Lite")
  #expect(throws: Failure.self) {
    try Decode.envelope(data(#"{"status_code":200,"body":{}}"#), provider: "codex", now: now)
  }
  #expect(try Decode.router(data(#"{"data":{"total_credits":42,"total_usage":23}}"#)).balance == 19)
}

struct Fake: Source {
  var indexes: [String]?
  func discover() throws -> [Credential] {
    guard let indexes else { throw Failure.invalid }
    return indexes.map { Credential(provider: "claude", index: $0) }
  }
  func fetch(_ credential: Credential) throws -> Usage {
    if credential.index == "bad" {
      return try Decode.envelope(
        data(#"{"status_code":429,"header":{"Retry-After":["900"]}}"#), provider: "claude", now: now
      )
    }
    return Usage(windows: [WindowLimit(label: "Weekly", used: 61)])
  }
}

@Test func partialFailure() async throws {
  let id = Credential(provider: "claude", index: "bad").id
  let old = Snapshot(accounts: [
    Account(id: id, provider: "claude", usage: Usage(plan: "Max"), fetched: now)
  ])
  let mixed = await old.refreshed(using: Fake(indexes: ["bad", "good"]), now: now)
  #expect(mixed.accounts[0].retry == now.addingTimeInterval(900))
  #expect(mixed.accounts[0].usage?.plan == "Max")
  #expect(mixed.accounts[1].usage?.windows.first?.used == 61)
  let failed = await mixed.refreshed(using: Fake(), now: now.addingTimeInterval(86400))
  #expect(failed.accounts.count == 2)
  #expect(failed.accounts.allSatisfy { $0.usage == nil })
  let recovered = await mixed.refreshed(using: Fake(indexes: ["good"]), now: now)
  #expect(recovered.accounts.count == 1)
  #expect(!String(decoding: try JSONEncoder().encode(mixed), as: UTF8.self).contains("bad"))
}

@Test func incompleteDiscovery() async throws {
  struct Partial: Source {
    func discover() throws -> [Credential] {
      try Decode.credentials(
        data(#"{"files":[{"provider":"codex"},{"provider":"claude","auth_index":"ok"}]}"#))
    }
    func fetch(_ item: Credential) throws -> Usage { Usage(plan: "Max") }
  }
  let result = await Snapshot().refreshed(using: Partial())
  #expect(result.accounts[0].usage?.plan == "Max")
  #expect(result.accounts[1].issue == "Missing auth index")
}

@Test func reloadPolicy() {
  let sample = Snapshot.example(at: now)
  var copy = sample
  copy.checked = .now
  copy.accounts[0].fetched = .now
  #expect(!sample.changedContent(from: copy))
  copy.accounts[0].issue = "Rate limited"
  #expect(sample.changedContent(from: copy))
}

@Test func boundedConcurrency() async {
  actor Batch: Source {
    var active = 0
    var peak = 0
    func discover() -> [Credential] {
      (0..<12).map { Credential(provider: "codex", index: String($0)) }
    }
    func fetch(_ item: Credential) async throws -> Usage {
      active += 1
      peak = max(peak, active)
      defer { active -= 1 }
      try await Task.sleep(for: .milliseconds(5))
      return Usage(plan: item.index)
    }
  }
  let batch = Batch()
  let result = await Snapshot().refreshed(using: batch)
  #expect(await batch.peak <= 4)
  #expect(result.accounts.compactMap { $0.usage?.plan } == (0..<12).map(String.init))
}

@Test func proxyThrottle() async {
  let limited = Failure.status(429, management: true, after: "1200", now: now)
  let snapshot = Snapshot(issue: limited.message, retry: limited.retry)
  let result = await snapshot.refreshed(
    using: Fake(indexes: ["ignored"]), now: now.addingTimeInterval(600))
  #expect(result == snapshot)
  #expect(
    Failure.status(401, management: true, after: nil, now: now).message
      != Failure.status(401, management: false, after: nil, now: now).message)
}

@Test func dashboardCoverage() throws {
  let items = try Decode.credentials(
    data(
      #"{"credentials":[{"provider":"antigravity","authIndex":"a","attributes":{"project_id":"hidden"}},{"type":"grok","auth_index":"g"},{"provider":"copilot","auth_index":"c","quota_plugin_id":"github"},{"provider":"kimi","disabled":"true"}]}"#
    ))
  #expect(items.map(\.provider) == ["antigravity", "copilot", "xai"])
  #expect(items[0].project == "hidden")
  #expect(items[1].plugin == "github")
  let groups = Decode.grouped(
    try Decode.object(
      data(
        #"{"groups":[{"displayName":"Gemini","buckets":[{"window":"5h","remainingFraction":1},{"window":"week","remainingFraction":0.99}]},{"display_name":"Claude and GPT","buckets":[{"window":"week","remaining_fraction":0}]}]}"#
      )))
  #expect(groups.windows.map(\.used) == [0, 1, 100])
  let billing = Decode.xai(
    try Decode.object(
      data(
        #"{"config":{"creditUsagePercent":36,"currentPeriod":{"end":"2026-12-14T05:24:00Z"},"monthlyLimit":{"val":200},"used":100,"onDemandCap":0,"productUsage":[{"product":"GrokBot","usagePercent":36}]}}"#
      )))
  #expect(billing.windows.map(\.used) == [36, 50])
  #expect(billing.windows.first?.reset != nil)
  #expect(billing.notes.count == 2)
  let claude = Decode.claude(
    try Decode.object(
      data(
        #"{"limits":[{"kind":"weekly_all","percent":3}],"seven_day":{"utilization":3},"seven_day_sonnet":{"utilization":17},"extra_usage":{"is_enabled":true,"currency":"SGD","used_credits":0,"monthly_limit":3000}}"#
      )))
  #expect(claude.windows.map(\.used) == [3, 17])
  #expect(claude.extraSpend == nil)
  #expect(
    Decode.devin(["userStatus": ["planStatus": ["weeklyQuotaRemainingPercent": 80]]]).windows.first?
      .used == 20)
  #expect(Decode.kimi(["usage": ["limit": 50, "remaining": 10]], now).windows.first?.used == 80)
}

@Test func manualExpiry() throws {
  let grants = try Decode.grants(
    try Decode.object(
      data(
        #"{"cedar_ember":{"grants":[{"resets_left":2,"ends_at":1700086400},{"resets_left":0}]}}"#)),
    claude: true)
  #expect(grants.count == 1)
  #expect(grants.first?.count == 2)
  #expect(grants[0].urgent(now))
  #expect(!grants[0].urgent(now.addingTimeInterval(-1)))
  #expect(!grants[0].urgent(now.addingTimeInterval(86400)))
  let credits = try Decode.grants(
    try Decode.object(
      data(
        #"{"credits":[{"status":"available","reset_type":"codex_rate_limits","expires_at":"2026-12-26T06:19:00Z"},{"status":"consumed","reset_type":"codex_rate_limits"},{"status":"available","reset_type":"other"}]}"#
      )), claude: false)
  #expect(credits.count == 1)
  #expect(credits.first?.expires != nil)
  #expect(throws: Failure.self) { try Decode.grants([:], claude: true) }
}

@Test func history() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = History(location: directory.appending(path: "test.sqlite"))
  func record(_ seconds: Double, _ used: Double, issue: String? = nil) async throws {
    let date = now.addingTimeInterval(seconds)
    let window = WindowLimit(label: "Weekly", used: used, reset: now.addingTimeInterval(3600))
    let account = Account(
      id: "A", provider: "claude", usage: Usage(windows: [window]), fetched: date, issue: issue)
    try await store.record(Snapshot(accounts: [account], checked: date), now: date)
  }
  try await record(-91 * 86400, 99)
  try await record(0, 80)
  try await record(300, 5, issue: "Cached")
  try await record(600, 3)
  try await record(600, 3)
  try await record(3601, 0)
  let points = try await store.samples("A", "Weekly", since: .distantPast)
  try #require(points.count == 3)
  #expect(points[1].early(after: points[0]))
  #expect(!points[2].early(after: points[1]))
  #expect(try await store.samples("B", "Weekly", since: .distantPast).isEmpty)
}

@Test func compactQuotaPresentation() {
  let sample = WindowLimit(label: "Gemini Models · Weekly Limit Remaining", used: 1.44)
  #expect(sample.displayName == "Gemini · Weekly")
  #expect(
    sample.remainingPercent == 98.56.formatted(.number.precision(.fractionLength(0...1))) + "%")
  #expect(WindowLimit(label: "Extra", used: 101).remainingPercent == "0%")
  let later = Grant(count: 1, expires: now.addingTimeInterval(90000))
  let urgent = Grant(count: 2, expires: now.addingTimeInterval(3600))
  let unknown = Grant(count: 1, expires: nil)
  let usage = Usage(grants: [unknown, later, Grant(count: 1, expires: now), urgent])
  #expect(usage.activeGrants(at: now) == [urgent, later, unknown])
}

@Test func menuVisibilityDoesNotFilterAccounts() {
  var snapshot = Snapshot.dashboardExample(at: now)
  let peak = WindowLimit(label: "Weekly · Fable", used: 98, scoped: true)
  snapshot.accounts.append(Account(id: "second", provider: "claude", usage: Usage(windows: [peak])))
  let all = snapshot.menuDials(hidden: "")
  #expect(all.map(\.id) == ["claude", "codex", "antigravity", "xai"])
  #expect(all.first?.peak?.used == 4)
  #expect(snapshot.menuDials(hidden: "claude,xai").map(\.id) == ["codex", "antigravity"])
  #expect(snapshot.menuDials(hidden: "claude,codex,antigravity,xai").isEmpty)
  #expect(snapshot.accounts.count == 5)
  #expect(snapshot.windows.map(\.used).max() == 98)
  snapshot.accounts.append(Account(id: "new", provider: "kimi", issue: "Offline"))
  let new = snapshot.menuDials(hidden: "claude,codex,antigravity,xai")
  #expect(new.count == 1)
  #expect(new.first?.stale == true)
  #expect(new.first?.peak == nil)
  snapshot.accounts[5].usage = Usage(windows: [WindowLimit(label: "Weekly", used: 0)])
  #expect(snapshot.providers.last?.peak?.used == 0)
}

@Test func endpointValidation() throws {
  let base = try Endpoint(" https://Proxy.EXAMPLE:443/team/v8/management/ ")
  #expect(base.address == "https://proxy.example/team")
  #expect(try Endpoint("https://proxy.example/team/v0/management") == base)
  #expect(try Endpoint("http://127.0.0.1:8317/").address == "http://127.0.0.1:8317")
  #expect(try Endpoint("http://[::1]:8317").address == "http://[::1]:8317")
  for value in [
    "http://proxy.example", "http://localhost.other", "https://a:b@server",
    "https://example#secret", "https://example/?key=value", "https://host:70000", "https://host:0",
    "https://host:", "ftp://host", "https://host/../other", "https://host/%2f", "https://",
    "invalid",
  ] {
    #expect(throws: Failure.self) { try Endpoint(value) }
  }
}

@Test func credentialIsolation() throws {
  let current = try #require(Connection.active(saved: nil, trustedHost: "proxy.example:9443"))
  let same = try Connection.candidate(
    current: current, address: "https://proxy.example:9443/", key: "")
  #expect(same.0 == current)
  #expect(same.1 == nil)
  #expect(Connection.active(saved: "invalid", trustedHost: "proxy.example") == nil)
  #expect(Connection.active(saved: nil, trustedHost: nil) == nil)
  for url in [
    "https://other.example", "https://proxy.example:9444", "https://proxy.example:9443/team",
  ] {
    #expect(throws: Failure.self) {
      try Connection.candidate(current: current, address: url, key: "")
    }
  }
  let changed = try Connection.candidate(
    current: current, address: current.endpoint.address, key: " test-fixture ")
  #expect(changed.0 == .custom(current.endpoint))
  #expect(changed.1 == "test-fixture")
  #expect(throws: Failure.self) { try Connection.validate("bad\nheader") }
  let account = Credential(provider: "codex", index: "a")
  var other = account
  other.endpointID = current.endpoint.identifier
  #expect(account.id != other.id)
  #expect(!other.id.contains("proxy"))
}

@Test func snapshotIsolation() throws {
  var original = Snapshot.example(at: .now)
  original.retry = .now
  #expect(original.scoped(to: nil) == original)
  let other = original.scoped(to: "other")
  #expect(other == Snapshot(connectionID: "other"))
  #expect(other.scoped(to: nil) == Snapshot())
  #expect(try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(other)) == other)
}

@Test func compactOverview() {
  let now = Date()
  let snapshot = Snapshot.dashboardExample(at: now)
  let rows = snapshot.providers
  #expect(
    rows.map { $0.subtitle(accounts: snapshot.accounts, now: now, remaining: false) } == [
      "Weekly · Fable 2%", "Weekly · 1 reset", "Gemini · Weekly", "Weekly · SuperGrok",
    ])
  #expect(rows.map { $0.peak?.used } == [4, 13, 1.4, 36])
  #expect(snapshot.windows.count == 8)
}

@MainActor @Test func providerArtwork() throws {
  let logos = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appending(path: "Logos")
  for provider in [
    "claude", "codex", "antigravity", "xai", "kimi", "devin", "github-copilot",
    "muse", "google-ultra", "openai", "vertex", "stepfun", "deepseek", "glm",
    "qwen", "iflow", "minimax", "xiaomi",
  ] {
    for dark in [false, true] {
      let name = try #require(ProviderMark.asset(provider, dark: dark))
      #expect(
        FileManager.default.fileExists(atPath: logos.appending(path: "provider-\(name).png").path))
    }
  }
  #expect(ProviderMark.asset("xai", dark: true) == "grok-dark")
  #expect(ProviderMark.asset("unknown", dark: false) == nil)
}

@Test func dialAndMeterMode() {
  let peak = WindowLimit(label: "Weekly", used: 4)
  #expect(peak.fillFraction(remaining: false) == 0.04)
  #expect(peak.fillFraction(remaining: true) == 0.96)
  #expect(WindowLimit(label: "Weekly", used: 0).fillFraction(remaining: true) == 1)
  #expect(WindowLimit(label: "Weekly", used: 110).fillFraction(remaining: true) == 0)
}

@Test func automaticRefreshSchedule() {
  let cached = Snapshot(checked: now)
  #expect(RefreshInterval.standard.seconds == 600)
  #expect(RefreshInterval.standard.isDue(Snapshot(), at: now))
  #expect(!RefreshInterval.standard.isDue(cached, at: now.addingTimeInterval(599)))
  #expect(RefreshInterval.standard.isDue(cached, at: now.addingTimeInterval(600)))
  let minimum = RefreshInterval(minutes: -1)
  #expect(minimum.minutes == 4)
  #expect(!minimum.isDue(cached, at: now.addingTimeInterval(239)))
  #expect(minimum.isDue(cached, at: now.addingTimeInterval(240)))
  #expect(!RefreshInterval(minutes: 17).isDue(cached, at: now.addingTimeInterval(600)))
  let limited = Failure.status(429, management: true, after: "1200", now: now)
  let blocked = Snapshot(retry: limited.retry, checked: now)
  #expect(!minimum.isDue(blocked, at: now.addingTimeInterval(1199)))
  #expect(minimum.isDue(blocked, at: now.addingTimeInterval(1200)))
  #expect(
    Failure.status(429, management: false, after: nil, now: now).retry
      == now.addingTimeInterval(600))
}

@Test func defaultChartWindow() {
  let short = WindowLimit(label: "5 hours", used: 88)
  let fable = WindowLimit(label: "Weekly · Fable", used: 99, scoped: true)
  let main = WindowLimit(label: "Weekly", used: 4)
  let grouped = WindowLimit(label: "Gemini Models · Weekly Limit Remaining", used: 5)
  var usage = Usage(windows: [short, fable, main])
  #expect(usage.chartWindow(selected: nil) == main)
  #expect(usage.chartWindow(selected: fable.label) == fable)
  usage.windows = [short, grouped]
  #expect(usage.chartWindow(selected: fable.label) == grouped)
  #expect(usage.chartWindow(selected: short.label) == short)
  #expect(Usage(windows: [short]).chartWindow(selected: nil) == short)
  #expect(Usage().chartWindow(selected: nil) == nil)
}

@Test func timeAndPace() {
  let reset = now.addingTimeInterval(4 * 86400)
  var window = WindowLimit(label: "Weekly", used: 64, reset: reset)
  let samples = (0...48).map { i in
    Sample(
      date: now.addingTimeInterval(Double(i - 48) * 3600), used: 28 + 0.75 * Double(i), reset: reset
    )
  }
  let options = DisplayOptions(remaining: true)
  #expect(window.marker(at: now, options: options) == 4.0 / 7)
  #expect(window.marker(at: now, options: DisplayOptions()) == 1 - 4.0 / 7)
  #expect(window.marker(at: reset, options: options) == nil)
  #expect(
    WindowLimit(label: "Other", used: 20, reset: reset).marker(at: now, options: options) == nil)
  window.pace = window.forecast(samples, at: now)
  #expect(window.pace?.exhaustion == now.addingTimeInterval(172800))
  #expect(window.forecast(Array(samples.suffix(20)), at: now) == nil)
  var gap = samples
  gap.removeSubrange(12...22)
  #expect(window.forecast(gap, at: now) == nil)
  for bad in [
    Sample(date: samples[24].date, used: 12, reset: reset),
    Sample(date: samples[24].date, used: 46, reset: reset.addingTimeInterval(600)),
  ] {
    var changed = samples
    changed[24] = bad
    #expect(window.forecast(changed, at: now) == nil)
  }
  var a = Account(id: "a", provider: "claude", usage: Usage(windows: [window]), fetched: now)
  func showsRisk(_ date: Date) -> Bool {
    let snapshot = Snapshot(accounts: [a])
    if case .risk = snapshot.highlights(
      at: date, options: options, dials: snapshot.providers, notices: []
    ).first {
      return true
    }
    return false
  }
  #expect(showsRisk(now))
  #expect(!showsRisk(now.addingTimeInterval(1800)))
  a.issue = "Offline"
  #expect(!showsRisk(now))
}

@Test func proxyDashboard() throws {
  #expect(
    try Endpoint("https://proxy.example:8443/team/v0/management").dashboard?.absoluteString
      == "https://proxy.example:8443/team/management.html#/quota")
  #expect(
    try Endpoint("http://127.0.0.1:8317/").dashboard?.absoluteString
      == "http://127.0.0.1:8317/management.html#/quota")
}

@Test func widgetPositions() throws {
  let weekly = WindowLimit(label: "Weekly", used: 39)
  let high = WindowLimit(label: "5 hours", used: 82)
  let snapshot = Snapshot(accounts: [
    Account(id: "a", provider: "claude", usage: Usage(windows: [weekly, high])),
    Account(id: "b", provider: "claude", usage: Usage(windows: [weekly])),
  ])
  #expect(snapshot.slots([nil, nil]).map { $0?.id } == ["a/5 hours", "b/Weekly"])
  #expect(snapshot.slots([nil, "a/Weekly"]).map { $0?.id } == ["b/Weekly", "a/Weekly"])
  #expect(snapshot.slots(["missing", nil]).map { $0?.id } == [nil, "a/5 hours"])
  let url = try #require(snapshot.readings.first?.detailURL)
  #expect(
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value == "a/Weekly")
}

@Test func tenMinuteShortWindowForecast() {
  let reset = now.addingTimeInterval(7200)
  let window = WindowLimit(label: "5 hours", used: 90, reset: reset)
  let samples = (0...10).map { i in
    Sample(
      date: now.addingTimeInterval(Double(i - 10) * 600), used: 50 + Double(i) * 4, reset: reset)
  }
  #expect(window.forecast(samples, at: now) != nil)
  var gap = samples
  gap.remove(at: 4)
  #expect(window.forecast(gap, at: now) == nil)
}

@Test func overviewPinsFollowAccountAndWindow() throws {
  var snapshot = Snapshot.example(at: now)
  let weekly = QuotaTarget(account: "e1c9", label: "Weekly")
  let other = QuotaTarget(account: "a48d", label: "Weekly")
  let pins = OverviewPins(weekly, other)
  var options = DisplayOptions(remaining: true)
  options[pins: "claude", connection: nil] = pins
  let saved = try JSONEncoder().encode(options)
  options = try JSONDecoder().decode(DisplayOptions.self, from: saved)
  snapshot.accounts.reverse()
  let dial = try #require(snapshot.menuDials(hidden: "", options: options).first)
  #expect(dial.primary?.target == weekly)
  #expect(dial.peak?.used == 4)
  #expect(dial.secondary?.limit.used == 42)
  #expect(snapshot.windows.contains { $0.used >= 90 })
  #expect(snapshot.menuDials(hidden: "claude", options: options).allSatisfy { $0.id != "claude" })
  snapshot.connectionID = "another"
  #expect(snapshot.providers(options: options).first?.peak?.used == 42)
  snapshot.connectionID = nil
  snapshot.accounts.removeAll { $0.id == weekly.account }
  let missing = try #require(snapshot.providers(options: options).first)
  #expect(missing.stale && missing.peak == nil)
  #expect(missing.secondary?.target == other)
  options[pins: "claude", connection: nil] = nil
  #expect(snapshot.providers(options: options).first?.peak?.used == 42)
}

@Test func overviewSlotsAndLegacyDisplaySettings() throws {
  var options = try JSONDecoder().decode(
    DisplayOptions.self,
    from: data(
      #"{"remaining":true,"markers":false,"estimates":true,"reminders":false,"leadHours":12,"interval":300}"#
    ))
  #expect(options.remaining && !options.markers && options.overviewPins == nil)
  var snapshot = Snapshot.dashboardExample(at: now)
  let limits = snapshot.readings.filter { $0.account.provider == "antigravity" }
  let weekly = limits[0].target
  let session = limits[1].target
  func toggle(_ target: QuotaTarget) {
    options[pins: "antigravity", connection: nil] = OverviewPins.toggling(
      target, in: options[pins: "antigravity", connection: nil])
  }
  toggle(session)
  #expect(dial()?.primary?.target == session)
  toggle(weekly)
  #expect(dial()?.pins == OverviewPins(session, weekly))
  toggle(limits[2].target)
  #expect(dial()?.pins == OverviewPins(session, weekly))
  toggle(weekly)
  #expect(dial()?.pins == OverviewPins(session))
  toggle(weekly)
  toggle(session)
  #expect(dial()?.pins == OverviewPins(weekly))
  toggle(weekly)
  #expect(dial()?.pins == nil)
  snapshot.accounts[0].usage?.windows[1] = WindowLimit(label: session.label, used: 97)
  func dial() -> ProviderDial? {
    snapshot.providers(options: options).first { $0.id == "antigravity" }
  }
  #expect(dial()?.primary?.target == weekly)
  #expect(dial()?.secondary == nil)
  toggle(weekly)
  toggle(session)
  #expect(dial()?.secondary?.limit.used == 97)
  snapshot.accounts[0].usage?.windows.remove(at: 1)
  #expect(dial()?.secondary == nil)
  #expect(dial()?.stale == true)
}

@Test func earlyResetNoticesOnlyForNewSuccessfulSamples() async throws {
  let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: directory) }
  let store = History(location: directory.appending(path: "test.sqlite"))
  let start = Date.now
  func check(_ seconds: Double, _ used: Double, issue: String? = nil) async throws -> [EarlyReset] {
    let date = start.addingTimeInterval(seconds)
    let window = WindowLimit(
      label: "Gemini · Weekly", used: used, reset: start.addingTimeInterval(3600))
    let account = Account(
      id: "A", provider: "antigravity", usage: Usage(windows: [window]), fetched: date, issue: issue
    )
    return try await store.measured(Snapshot(accounts: [account], checked: date)).1
  }
  #expect(try await check(0, 78).isEmpty)
  #expect(try await check(100, 0, issue: "Offline").isEmpty)
  let events = try await check(600, 3)
  #expect(
    events == [
      EarlyReset(
        target: QuotaTarget(account: "A", label: "Gemini · Weekly"),
        date: start.addingTimeInterval(600), before: 78, after: 3)
    ])
  #expect(try await check(1200, 2.5).isEmpty)
  #expect(try await check(1800, 12).isEmpty)
  #expect(try await check(3480, 0).isEmpty)
}

@Test func bannerFollowsPrimaryThenOtherWindowsAndCredits() {
  var snapshot = Snapshot.dashboardExample(at: now)
  var options = DisplayOptions(leadHours: 6)
  let gemini = snapshot.readings[1]
  func ids() -> [String] {
    snapshot.highlights(
      at: now, options: options, dials: snapshot.providers(options: options), notices: []
    ).map(\.id)
  }
  #expect(ids() == ["refill/d/Weekly", "refill/" + gemini.id, "expiry/c"])
  options[pins: "antigravity", connection: nil] = OverviewPins(
    gemini.target, snapshot.readings[0].target)
  #expect(ids().first == "refill/" + gemini.id)
  options.remaining = true
  #expect(ids().first == "refill/" + gemini.id)
  options[pins: "antigravity", connection: nil] = nil
  snapshot.accounts[0].usage?.windows[1] = WindowLimit(
    label: gemini.limit.label, used: 94, reset: now.addingTimeInterval(300))
  #expect(ids() == ["risk/" + gemini.id, "refill/d/Weekly", "expiry/c"])
}

@Test func warningsPrecedeRoutineRefills() {
  var snapshot = Snapshot.dashboardExample(at: now)
  let target = snapshot.readings[0].target
  let notice = EarlyReset(target: target, date: now, before: 78, after: 3)
  snapshot.accounts[1].issue = "Offline"
  snapshot.accounts[3].usage?.windows[0] = WindowLimit(label: "Weekly", used: 98)
  let messages = snapshot.highlights(
    at: now, options: DisplayOptions(), dials: snapshot.providers, notices: [notice])
  #expect(
    messages.prefix(4).map(\.id) == ["stale/b", "risk/d/Weekly", "expiry/c", "early/" + target.id])
  #expect(Set(messages.map(\.id)).count == messages.count)
}

@Test func multiAccountPinsAndWarnings() throws {
  let now = Date.now
  let week = WindowLimit(label: "Weekly", used: 12)
  let short = WindowLimit(label: "5 hours", used: 96)
  let work = Account(
    id: "abcd123", provider: "codex", usage: Usage(windows: [short, week]), fetched: now)
  let personal = Account(
    id: "abcd215", provider: "codex", usage: Usage(windows: [week]), fetched: now)
  let snapshot = Snapshot(accounts: [personal, work])
  #expect(snapshot.accountCode(work) == "#ABCD1")
  #expect(snapshot.accountCode(personal) == "#ABCD2")
  let first = try #require(personal.overviewTargets(nil).first)
  let second = try #require(work.overviewTargets(nil).first)
  #expect(second.label == "Weekly")
  var options = DisplayOptions()
  options[pins: "codex", connection: nil] = OverviewPins(first, second)
  let dials = snapshot.providers(options: options)
  #expect(dials.count == 1)
  #expect(dials.first?.primary?.target == first)
  #expect(dials.first?.secondary?.target == second)
  guard
    case .risk(let reading) = snapshot.highlights(
      at: now, options: options, dials: dials, notices: []
    ).first
  else {
    Issue.record("Missing risk on an unpinned window")
    return
  }
  #expect(reading.account.id == work.id && reading.limit.label == short.label)
  let session = QuotaTarget(account: work.id, label: short.label)
  #expect(work.overviewTargets(OverviewPins(session, second)) == [session, second])
  #expect(personal.overviewTargets(OverviewPins(session, second)) == [first])
}

@Test func disabledClaudeSpendSurvivesUntilRefill() throws {
  var usage = Decode.claude([
    "seven_day": ["utilization": 100, "resets_at": "2023-11-14T22:14:20Z"],
    "extra_usage": [
      "is_enabled": false, "disabled_reason": "out_of_credits",
      "used_credits": 1233, "monthly_limit": 3000, "currency": "SGD", "utilization": 41.1,
    ],
  ])
  let spend = try #require(usage.overviewSpend(at: now))
  #expect(spend.status == "Out of credits")
  #expect(spend.currency == "SGD" && spend.cents == 1233)
  #expect(abs(try #require(spend.percent) - 41.1) < 0.001)
  #expect(usage.windows.count == 1)
  #expect(usage.overviewSpend(at: now + 60) == nil)
  usage.windows[0] = WindowLimit(label: "Weekly", used: 1)
  #expect(usage.overviewSpend(at: now) == nil)
  #expect(usage.extraSpend == spend)
}

@Test func xaiExtraSpendIsIndependentOfPrepaidBalance() {
  var usage = Decode.xai([
    "config": ["creditUsagePercent": 100, "prepaidBalance": 4671, "onDemandCap": 0]
  ])
  #expect(usage.extraSpend == nil)
  usage.merge(Decode.xai(["config": ["on_demand_used": ["val": "329"], "on_demand_cap": 1000]]))
  #expect(usage.overviewSpend(at: now)?.cents == 329)
  #expect(usage.extraSpend?.cap == 1000)
  #expect(usage.windows.count == 1)
  let uncapped = Decode.xai(["config": ["onDemandUsed": 49]])
  #expect(uncapped.extraSpend?.cents == 49 && uncapped.extraSpend?.percent == nil)
  let zero = Decode.xai(["config": ["used": 1300, "monthlyLimit": 1000, "onDemandUsed": 0]])
  #expect(zero.extraSpend == nil)
}

@Test func inferredSpendRequiresAPositiveCapAndLimit() {
  let disabled = Decode.xai(["config": ["monthlyLimit": 1000, "used": 1300, "onDemandCap": 0]])
  #expect(disabled.extraSpend == nil)
  let enabled = Decode.xai(["config": ["monthlyLimit": 1000, "used": 1300, "onDemandCap": 600]])
  #expect(enabled.extraSpend?.status == "Estimated from monthly usage")
  #expect(enabled.extraSpend?.percent == 50)
}

@Test func refilledWindowsStopWarning() {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let live = WindowLimit(label: "Weekly", used: 96, reset: now + 60)
  let refilled = WindowLimit(label: "Weekly", used: 96, reset: now)
  #expect(live.critical(now) && !live.due(now))
  #expect(!refilled.critical(now) && refilled.due(now))
  #expect(WindowLimit(label: "Weekly", used: 96).critical(now))
  #expect(refilled.spoken(now, remaining: false) == "96% used, reset due")
  let snapshot = Snapshot(accounts: [
    Account(id: "a", provider: "claude", usage: Usage(windows: [refilled]), fetched: now)
  ])
  #expect(
    snapshot.highlights(
      at: now, options: DisplayOptions(), dials: snapshot.providers, notices: []
    ).isEmpty)
}

@Test func failedConnectionReportsOnce() {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  var snapshot = Snapshot.dashboardExample(at: now)
  snapshot.issue = "Cannot reach proxy"
  for i in snapshot.accounts.indices {
    snapshot.accounts[i].issue = "Discovery failed"
    snapshot.accounts[i].fetched = now - Double(i) * 60 - 60
  }
  let rows = snapshot.highlights(
    at: now, options: DisplayOptions(), dials: snapshot.providers, notices: [])
  #expect(rows.map(\.id) == ["offline"])
  guard case .offline(let issue, let last) = rows[0] else { return }
  #expect(issue == "Cannot reach proxy" && last == now - 60)
  #expect(snapshot.accounts.allSatisfy(snapshot.explains))
  snapshot.accounts[1].fetched = now - 7200
  #expect(!snapshot.explains(snapshot.accounts[1]))
  snapshot.issue = nil
  #expect(!snapshot.explains(snapshot.accounts[0]))
}

@Test func sharingSurvivesUnusualReadings() throws {
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  let snapshot = Snapshot(accounts: [
    Account(
      id: "a", provider: "claude",
      usage: Usage(windows: [
        WindowLimit(label: "Weekly", used: 137.4), WindowLimit(label: "Weekly", used: 12),
        WindowLimit(label: "Daily", used: -4), WindowLimit(label: "Monthly", used: .nan),
      ]), fetched: now)
  ])
  let mirror = snapshot.projected(
    source: "mac", key: SymmetricKey(size: .bits256), options: DisplayOptions(), hidden: "",
    now: now)
  let shared = try Mirror.decode(mirror.encoded(now: now), now: now)
  #expect(shared.accounts[0].windows.map(\.used) == [100, 0])
}

@Test func refreshIntervalStaysWithinReadingLifetime() {
  #expect(RefreshInterval(minutes: 1).minutes == 4)
  #expect(RefreshInterval(minutes: .max).minutes == 720)
}
