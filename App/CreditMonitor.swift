import CryptoKit
import Foundation
import UserNotifications

struct CreditSettings: Codable, Equatable {
  var router = true
  var eleven = false
  var analytics = false
  var dollars = 10.0
  var credits = 10000.0
  var alerts = false

  func threshold(_ provider: CreditProvider) -> Double {
    provider == .router ? dollars : credits
  }

  static func read() -> Self {
    guard let data = UserDefaults.standard.data(forKey: "creditSettings"),
      let saved = try? JSONDecoder().decode(Self.self, from: data)
    else { return Self() }
    return saved
  }
}

extension CreditAccount {
  static var examples: [Self] {
    var eleven = Self(id: "demo-eleven", provider: .eleven)
    var router = Self(id: "demo-router", provider: .router)
    let now = Date.now
    for hour in -48...0 {
      let date = now.addingTimeInterval(Double(hour) * 3600)
      eleven.record(
        CreditReport(
          provider: .eleven, remaining: 38400 - Double(hour) * 210, allowance: 100000,
          used: 61600 + Double(hour) * 210, renewal: now.addingTimeInterval(12 * 86400),
          tier: "Creator", overage: "$0.00",
          products: ["text_to_speech": 14000, "music": 4000, "other": 2000]), at: date)
      router.record(
        CreditReport(
          provider: .router, remaining: 11.45 - Double(hour) * 0.03, allowance: 130,
          used: 118.55 + Double(hour) * 0.03,
          keySpend: ["usage": 60.4, "usage_monthly": 1.57, "usage_weekly": 0, "usage_daily": 0]),
        at: date)
    }
    return [eleven, router]
  }

  func low(_ settings: CreditSettings) -> Bool {
    guard error == nil, let remaining = report?.remaining else { return false }
    return remaining <= settings.threshold(provider)
  }
}

extension Monitor {
  private var creditFile: URL {
    URL.applicationSupportDirectory.appending(path: "QuotaBuoy/credits.json")
  }

  var visibleCredits: [CreditAccount] {
    credits.filter {
      demo
        || ($0.provider == .eleven
          ? creditSettings.eleven : creditSettings.router && connection != nil)
    }
    .sorted { ($0.provider.rawValue, $0.id) < ($1.provider.rawValue, $1.id) }
  }

  func loadCredits() {
    if demo {
      credits = CreditAccount.examples
      return
    }
    if let data = try? Data(contentsOf: creditFile),
      let saved = try? JSONDecoder().decode([CreditAccount].self, from: data)
    {
      credits = saved.filter {
        $0.provider == .eleven || $0.scope == connection?.endpoint.identifier
      }
    }
    expireCredits(at: .now)
  }

  func expireCredits(at now: Date) {
    for i in credits.indices
    where credits[i].report != nil
      && now.timeIntervalSince(credits[i].fetched ?? .distantPast) >= 86400
    {
      credits[i].report = nil
      credits[i].error = "Reading expired"
    }
  }

  func saveCredits() {
    guard !demo else { return }
    do {
      try FileManager.default.createDirectory(
        at: creditFile.deletingLastPathComponent(), withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700])
      try JSONEncoder().encode(credits).write(to: creditFile, options: .atomic)
      creditStorageError = false
    } catch { creditStorageError = true }
  }

  func receive(_ rows: [CreditAccount], for provider: CreditProvider) {
    credits.removeAll { $0.provider == provider }
    for var row in rows {
      if row.error == nil, let balance = row.report?.remaining {
        if !row.low(creditSettings) {
          row.notified = false
        } else if creditSettings.alerts && !row.notified {
          let content = UNMutableNotificationContent()
          content.title = row.provider.rawValue + " · Low balance"
          content.body =
            row.provider.amount(balance)
            + (provider == .eleven ? " credits remaining" : " remaining")
          let request = UNNotificationRequest(
            identifier: "balance-" + row.id, content: content, trigger: nil)
          UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
          row.notified = true
        }
      }
      credits.append(row)
    }
    saveCredits()
  }

  func refreshRouter(_ proxy: Proxy) async {
    guard creditSettings.router, let connection, !demo else { return }
    let previous = credits.filter {
      $0.provider == .router && $0.scope == connection.endpoint.identifier
    }
    do {
      var rows = try await proxy.routerBalances(previous: previous, at: .now)
      for i in rows.indices { rows[i].scope = connection.endpoint.identifier }
      routerStatus =
        rows.isEmpty
        ? "No enabled OpenRouter keys detected"
        : (rows.count == 1 ? "1 key detected" : "\(rows.count) keys detected")
      receive(rows, for: .router)
    } catch {
      routerStatus = (error as? Failure)?.message ?? "Discovery unavailable"
      receive(
        previous.map {
          var row = $0
          row.error = routerStatus
          return row
        }, for: .router)
    }
  }

  func saveEleven(_ raw: String) async throws {
    guard !demo, !elevenBusy else { throw Failure.invalid }
    elevenBusy = true
    defer { elevenBusy = false }
    guard let key = try? Connection.validate(raw) else {
      throw Failure(message: "Enter a valid ElevenLabs API key.")
    }
    let report = try await Proxy.elevenLabs(
      key: key, analytics: creditSettings.analytics, now: .now)
    try Connection.saveElevenKey(key)
    creditSettings.eleven = true
    acceptEleven(report, key: key)
  }

  private func acceptEleven(_ report: CreditReport, key: String) {
    let id = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    var row =
      credits.first { $0.provider == .eleven && $0.id == id }
      ?? CreditAccount(id: id, provider: .eleven)
    row.record(report, at: .now)
    elevenChecked = .now
    receive([row], for: .eleven)
  }

  func refreshEleven(force: Bool = false) {
    guard !demo, creditSettings.eleven, !elevenBusy else { return }
    let previous = credits.first { $0.provider == .eleven }
    guard (previous?.retry ?? .distantPast) <= Date.now,
      force
        || Date.now.timeIntervalSince(elevenChecked ?? previous?.fetched ?? .distantPast)
          >= interval.seconds
    else { return }
    elevenBusy = true
    elevenChecked = .now
    Task {
      defer { elevenBusy = false }
      do {
        let key = try Connection.elevenKey()
        let report = try await Proxy.elevenLabs(
          key: key, analytics: creditSettings.analytics, now: .now)
        acceptEleven(report, key: key)
      } catch {
        var row = previous ?? CreditAccount(id: "eleven", provider: .eleven)
        row.error = (error as? Failure)?.message ?? "ElevenLabs unavailable"
        row.retry = (error as? Failure)?.retry
        receive([row], for: .eleven)
      }
    }
  }
}
