import Foundation

extension Decode {
  static func date(_ value: Any?) -> Date? {
    if let n = number(value), n > 0, n < 1e14 {
      return Date(timeIntervalSince1970: n > 1e11 ? n / 1000 : n)
    }
    guard let s = value as? String else { return nil }
    return (try? Date(s, strategy: .iso8601))
      ?? (try? Date(s, strategy: .iso8601.time(includingFractionalSeconds: true)))
  }

  static func grouped(_ body: Object) -> Usage {
    let subscription = body["subscription"] as? Object
    var usage = Usage(
      plan: (subscription?["plan"] ?? subscription?["tierName"] ?? subscription?["tierId"])
        as? String)
    for (i, group) in (body["groups"] as? [Object] ?? []).enumerated() {
      let title = (group["displayName"] ?? group["display_name"]) as? String ?? "Group \(i+1)"
      for (j, b) in (group["buckets"] as? [Object] ?? []).enumerated() {
        let label =
          (b["displayName"] ?? b["display_name"] ?? b["window"]) as? String ?? "Limit \(j+1)"
        guard let left = number(b["remainingFraction"] ?? b["remaining_fraction"]),
          (0...1).contains(left)
        else {
          usage.notes.append(title + " · " + label + " unavailable")
          continue
        }
        usage.windows.append(
          WindowLimit(
            label: title + " · " + label, used: 100 - left * 100,
            reset: date(b["resetTime"] ?? b["reset_time"])))
      }
    }
    for metric in body["summary"] as? [Object] ?? [] {
      if let name = metric["label"] as? String, let value = number(metric["value"]) {
        usage.notes.append(
          name + " · " + value.formatted() + " "
            + ((metric["currency"] ?? metric["unit"]) as? String ?? ""))
      }
    }
    return usage
  }

  static func xai(_ body: Object) -> Usage {
    let c = body["config"] as? Object ?? [:]
    let period = (c["currentPeriod"] ?? c["current_period"]) as? Object
    let end = date(c["billingPeriodEnd"] ?? c["billing_period_end"])
    var usage = Usage()
    func cents(_ key: String, _ alias: String) -> Double? {
      let raw = c[key] ?? c[alias]
      return number((raw as? Object)?["val"] ?? raw)
    }
    if let used = number(c["creditUsagePercent"] ?? c["credit_usage_percent"]) {
      let monthly = (period?["type"] as? String)?.lowercased().contains("monthly") == true
      usage.windows.append(
        WindowLimit(
          label: monthly ? "Monthly credits" : "Weekly", used: used,
          reset: date(period?["end"]) ?? end))
    }
    let limit = cents("monthlyLimit", "monthly_limit")
    let spent = cents("used", "used")
    if let limit, limit > 0, let spent {
      usage.windows.append(
        WindowLimit(label: "Monthly", used: min(100, spent / limit * 100), reset: end))
    }
    let cap = cents("onDemandCap", "on_demand_cap")
    let explicit = cents("onDemandUsed", "on_demand_used")
    let excess: Double?
    if let spent, let limit, limit > 0, let cap, cap > 0 {
      excess = spent - limit
    } else {
      excess = nil
    }
    usage.extraSpend = ExtraSpend(
      explicit ?? excess, cap: cap, currency: "USD",
      status: explicit == nil
        ? "Estimated from monthly usage" : cap == 0 ? "Pay as you go disabled" : nil)
    if cap == 0 && usage.extraSpend == nil { usage.notes.append("Pay as you go disabled") }
    if let prepaid = cents("prepaidBalance", "prepaid_balance") {
      usage.notes.append(dollars(prepaid / 100) + " prepaid")
    }
    for product in (c["productUsage"] ?? c["product_usage"]) as? [Object] ?? [] {
      if let name = product["product"] as? String,
        let used = number(product["usagePercent"] ?? product["usage_percent"])
      {
        usage.notes.append(name + " · " + used.formatted() + "% of shared quota")
      }
    }
    return usage
  }

  static func kimi(_ body: Object, _ now: Date) -> Usage {
    var usage = Usage()
    func add(_ row: Object, _ name: String) {
      guard let limit = number(row["limit"]), limit > 0,
        let used = number(row["used"]) ?? number(row["remaining"]).map({ limit - $0 })
      else { return }
      let reset =
        date(row["reset_at"] ?? row["resetAt"] ?? row["reset_time"] ?? row["resetTime"])
        ?? number(row["reset_in"] ?? row["resetIn"] ?? row["ttl"]).map(now.addingTimeInterval)
      usage.windows.append(
        WindowLimit(label: row["name"] as? String ?? name, used: used / limit * 100, reset: reset))
    }
    for (i, item) in (body["limits"] as? [Object] ?? []).enumerated() {
      add(item["detail"] as? Object ?? item, item["name"] as? String ?? "Limit \(i+1)")
    }
    if let row = body["usage"] as? Object { add(row, "Weekly") }
    if let row = (body["usages"] as? Object)?["limit_month_total"] as? Object,
      let ratio = number(row["used_ratio"])
    {
      usage.windows.append(
        WindowLimit(label: "Monthly", used: ratio * 100, reset: date(row["reset_time"])))
    }
    return usage
  }

  static func devin(_ body: Object) -> Usage {
    let status = (body["userStatus"] as? Object)?["planStatus"] as? Object ?? [:]
    var usage = Usage(plan: (status["planInfo"] as? Object)?["planName"] as? String)
    for name in ["daily", "weekly"] {
      if let left = number(status[name + "QuotaRemainingPercent"]) {
        usage.windows.append(
          WindowLimit(
            label: name.capitalized, used: 100 - left,
            reset: date(status[name + "QuotaResetAtUnix"])))
      }
    }
    return usage
  }
}

extension Decode {
  static func grants(_ body: Object, claude: Bool) throws -> [Grant] {
    let source = claude ? body["cedar_ember"] as? Object : body
    guard let source else { throw Failure.invalid }
    let key = claude ? "grants" : "credits"
    if source[key] == nil,
      source["eligible"] as? Bool == false || number(source["available_count"]) == 0
    {
      return []
    }
    guard let rows = source[key] as? [Object] else { throw Failure.invalid }
    return try rows.compactMap { row -> Grant? in
      if claude {
        guard let count = row["resets_left"] as? Int, count >= 0, count <= 10000 else {
          throw Failure.invalid
        }
        guard count > 0 else { return nil }
        let label = String((row["label"] as? String ?? "Claude reset").prefix(120))
        return Grant(
          count: count, expires: date(row["ends_at"]), label: label,
          paused: row["paused"] as? Bool == true)
      }
      guard row["status"] as? String == "available",
        (row["reset_type"] ?? row["resetType"]) as? String == "codex_rate_limits"
      else { return nil }
      return Grant(count: 1, expires: date(row["expires_at"] ?? row["expiresAt"]))
    }.sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
  }
}
