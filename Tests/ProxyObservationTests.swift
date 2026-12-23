import Foundation
import Testing

@testable import QuotaCore

@Test func observedCredentialWindows() throws {
  let records = try Decode.credentials(
    data(
      """
      {"credentials":[
        {"provider":"claude","authIndex":"a","rate_limit_tier":"default_claude_max_20x",
         "quota":{"observed_at":"2023-11-14T22:13:20.000000000Z","signals":{
         "Anthropic-Ratelimit-Unified-5h-Utilization":"0","anthropic-ratelimit-unified-7d-utilization":"0.53",
         "Anthropic-Ratelimit-Unified-7d-Reset":"1700600000"}}},
        {"provider":"codex","auth_index":"b","quota":{"observed_at":1700000000,"signals":{
         "X-Codex-Primary-Used-Percent":"51","X-Codex-Primary-Window-Minutes":"10080",
         "X-Codex-Primary-Reset-After-Seconds":"600","X-Codex-Code-Review-Primary-Used-Percent":"9",
         "X-Codex-Code-Review-Primary-Window-Minutes":"300"}}},
        {"provider":"devin","auth_index":"c","quota":{"observed_at":1700000000,"signals":{
         "daily_quota_remaining_percent":"80","weekly_quota_remaining_percent":"5"}}}
      ]}
      """))
  let claude = try #require(records[0].recentObservation(at: now))
  #expect(claude.windows.map(\.used) == [0, 53])
  #expect(claude.windows.last?.reset == Date(timeIntervalSince1970: 1_700_600_000))
  #expect(records[0].plan == "Max 20×")
  #expect(records[0].recentObservation(at: now + 901) == nil)
  #expect(records[0].recentObservation(at: now - 1) == nil)
  let codex = try #require(records[1].recentObservation(at: now + 300))
  #expect(codex.windows.map(\.label) == ["Weekly", "Code review · 5 hours"])
  #expect(codex.windows.first?.reset == now + 600)
  #expect(records[1].recentObservation(at: now + 600) == nil)
  #expect(records[2].observation?.windows.map(\.used) == [20, 95])
}

@Test func pluginSelectionAndInvalidSignals() throws {
  let records = try Decode.credentials(
    data(
      """
      {"credentials":[
        {"provider":"antigravity","authIndex":"a","quota_plugin_id":"google-1","supports_quota":true},
        {"provider":"codex","authIndex":"b","quota_plugin_id":"../bad","quota":{"observed_at":1700000000,
          "signals":{"x-codex-primary-used-percent":"123","x-codex-primary-window-minutes":"300"}}},
        {"provider":"xai","authIndex":"c","metadata":{"quota_plugin_id":"ignored"}}
      ]}
      """))
  #expect(records[0].quotaPath(v8: true) == "plugins/google-1/quota")
  #expect(records[0].quotaPath(v8: false) == "quota/fetch")
  #expect(records[1].quotaPath(v8: true) == nil)
  #expect(records[1].observation == nil)
  #expect(records[2].quotaPath(v8: true) == nil)
  #expect(records[2].hasRelay)
}

@Test func passiveHistoryUsesObservationClock() async throws {
  struct Passive: Source {
    let signal: Usage
    func discover() async throws -> [Credential] {
      [Credential(provider: "claude", index: "A", observation: signal)]
    }
    func fetch(_ item: Credential) async throws -> Usage {
      item.observation ?? Usage(windows: [WindowLimit(label: "Weekly", used: 32)])
    }
  }
  let start = Date.now - 600
  let db = History(location: URL.temporaryDirectory.appending(path: UUID().uuidString))
  func source(_ time: Date, _ used: Double) -> Passive {
    Passive(
      signal: Usage(
        windows: [WindowLimit(label: "Weekly", used: used, reset: start + 86400)], observedAt: time)
    )
  }
  let one = await Snapshot().refreshed(using: source(start, 80), now: start + 20)
  _ = try await db.measured(one)
  let two = await one.refreshed(using: source(start + 260, 30), now: start + 300)
  #expect(try await db.measured(two).1.count == 1)
  let repeated = await two.refreshed(using: source(start + 260, 30), now: start + 400)
  #expect(try await db.measured(repeated).1.isEmpty)
  #expect(repeated.accounts[0].fetched == start + 260)
  let samples = try await db.samples(one.accounts[0].id, "Weekly", since: start - 1)
  #expect(samples.count == 2)
  let older = await repeated.refreshed(using: source(start, 80), now: start + 500)
  #expect(older.accounts[0].usage?.windows.first?.used == 32)
}

@Test @MainActor func distinctProviderMonograms() {
  let providers = [
    "claude", "codex", "xai", "antigravity", "github-copilot", "kimi", "devin", "gemini", "muse",
    "elevenlabs", "openrouter",
  ]
  #expect(Set(providers.map { ProviderMonogram.letters($0) }).count == providers.count)
  #expect(ProviderMonogram.letters("openrouter-direct") == "OR")
  #expect(ProviderMonogram.letters("grok") == "X")
}
