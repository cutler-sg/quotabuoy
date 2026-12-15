import Foundation

enum CreditProvider: String, Codable, Sendable, CaseIterable {
  case eleven = "ElevenLabs"
  case router = "OpenRouter"

  func amount(_ value: Double) -> String {
    self == .router ? dollars(value) : value.formatted(.number.precision(.fractionLength(0...1)))
  }
}

struct CreditReport: Codable, Equatable, Sendable {
  let provider: CreditProvider
  var remaining: Double?
  var allowance: Double?
  var used: Double?
  var renewal: Date?
  var tier: String?
  var overage: String?
  var products: [String: Double] = [:]
  var keySpend: [String: Double] = [:]
  var keyRemaining: Double?
  var issue: String?

  var fraction: Double? {
    guard provider == .eleven, let used, let allowance, allowance > 0 else { return nil }
    return min(1, max(0, used / allowance))
  }

  static func eleven(_ data: Data) throws -> Self {
    let body = try Decode.object(data)
    guard let total = Decode.number(body["character_limit"]), total >= 0,
      let used = Decode.number(body["character_count"]), used >= 0
    else { throw Failure.invalid }
    var report = Self(
      provider: .eleven, remaining: max(0, total - used), allowance: total, used: used)
    if let reset = Decode.number(body["next_character_count_reset_unix"]), reset > 0 {
      report.renewal = Date(timeIntervalSince1970: reset)
    }
    if let tier = body["tier"] as? String, tier.count < 40 { report.tier = tier.capitalized }
    if let price = body["current_overage"] as? Decode.Object,
      let amount = Decode.number(price["amount"]), let currency = price["currency"] as? String,
      currency.count == 3
    {
      report.overage = amount.formatted(.currency(code: currency.uppercased()))
    }
    return report
  }

  static func productUsage(_ data: Data) throws -> [String: Double] {
    let body = try Decode.object(data)
    guard let columns = body["columns"] as? [String],
      let items = body["rows"] as? [[Any]],
      let product = columns.firstIndex(of: "product_type")
    else { throw Failure.invalid }
    let units = body["column_units"] as? [Any] ?? []
    guard
      let value = columns.firstIndex(where: {
        ["credits", "total_credits", "credit_usage", "credits_used"].contains($0)
      })
        ?? units.firstIndex(where: { ($0 as? String)?.lowercased() == "credits" })
    else { throw Failure.invalid }
    var result = [String: Double]()
    for item in items where item.count > max(product, value) {
      if let name = item[product] as? String, let number = Decode.number(item[value]), number > 0 {
        result[name, default: 0] += number
      }
    }
    return result
  }

  static func router(account: Decode.Object?, key: Decode.Object?) throws -> Self {
    var report = Self(provider: .router)
    if let values = account?["data"] as? Decode.Object,
      let total = Decode.number(values["total_credits"]),
      let spent = Decode.number(values["total_usage"]),
      (total - spent).isFinite
    {
      report.remaining = total - spent
      report.allowance = total
      report.used = spent
    }
    if let values = key?["data"] as? Decode.Object {
      for field in ["usage", "usage_daily", "usage_weekly", "usage_monthly"] {
        report.keySpend[field] = Decode.number(values[field])
      }
      report.keyRemaining = Decode.number(values["limit_remaining"])
    }
    guard report.remaining != nil || !report.keySpend.isEmpty else { throw Failure.invalid }
    if report.remaining == nil {
      report.issue = "Account balance unavailable"
    } else if report.keySpend.isEmpty {
      report.issue = "Key usage unavailable"
    }
    return report
  }
}

// Only decode routing metadata. Never retain upstream API keys or custom headers.
private struct CompatibilityGroup: Decodable {
  struct Entry: Decodable {
    let auth_index: String?
    let disabled: Bool?
    let base: String?
    enum CodingKeys: String, CodingKey {
      case auth_index, disabled
      case base = "base-url"
    }
  }
  let base: String?
  let keys: [Entry]?
  let disabled: Bool?
  enum CodingKeys: String, CodingKey {
    case base = "base-url"
    case keys, disabled
  }
}

enum RouterDiscovery {
  static func indices(_ data: Data) throws -> [String] {
    let allowed = ["https://openrouter.ai/api/v1", "https://openrouter.ai/api/v1/"]
    let groups = try JSONDecoder().decode([CompatibilityGroup]?.self, from: data) ?? []
    var indices = Set<String>()
    for group in groups where group.disabled != true && allowed.contains(group.base ?? "") {
      for entry in group.keys ?? [] where entry.disabled != true {
        guard entry.base.map(allowed.contains) ?? true, let id = entry.auth_index,
          !id.isEmpty
        else { continue }
        indices.insert(id)
      }
    }
    return indices.sorted()
  }
}

struct CreditPoint: Codable, Equatable, Sendable {
  let date: Date
  let remaining: Double
}

struct CreditAccount: Identifiable, Codable, Sendable {
  let id: String
  let provider: CreditProvider
  var scope: String?
  var report: CreditReport?
  var fetched: Date?
  var error: String?
  var retry: Date?
  var points: [CreditPoint] = []
  var notified = false

  mutating func record(_ value: CreditReport, at now: Date) {
    report = value
    fetched = now
    error = nil
    retry = nil
    points.removeAll { now.timeIntervalSince($0.date) > 90 * 86400 }
    guard let amount = value.remaining else { return }
    // Keep the last reading per hour, but preserve refills as separate points.
    if let last = points.last, amount <= last.remaining,
      floor(last.date.timeIntervalSince1970 / 3600) == floor(now.timeIntervalSince1970 / 3600)
    {
      points.removeLast()
    }
    points.append(CreditPoint(date: now, remaining: amount))
  }

  func estimate(at now: Date) -> Date? {
    guard error == nil, let current = report?.remaining, current > 0,
      let end = points.last, now.timeIntervalSince(end.date) < 86400
    else { return nil }
    var start = end
    for p in points.reversed().dropFirst() {
      guard p.remaining >= start.remaining, end.date.timeIntervalSince(p.date) <= 7 * 86400,
        start.date.timeIntervalSince(p.date) <= 6 * 3600
      else { break }
      start = p
    }
    let span = end.date.timeIntervalSince(start.date)
    guard span >= 86400, start.remaining > current else { return nil }
    let date = end.date.addingTimeInterval(current * span / (start.remaining - current))
    guard date > now, date < (report?.renewal ?? .distantFuture),
      date.timeIntervalSince(now) <= 90 * 86400
    else { return nil }
    return date
  }
}
