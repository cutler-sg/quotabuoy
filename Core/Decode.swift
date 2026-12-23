import CoreFoundation
import CryptoKit
import Foundation

struct Credential: Sendable {
  let provider: String
  let index: String
  var missingPosition: Int?
  var direct = false
  var project: String?
  var userID: String?
  var plugin: String?
  var plan: String?
  var supportsQuota = false
  var observation: Usage?
  var international = false
  var endpointID: String?
  var id: String {
    let identity =
      missingPosition.map { "missing:\($0):\(provider)" }
      ?? (direct ? "direct" : "\(provider):\(index)")
    let scoped = endpointID.map { $0 + ":" + identity } ?? identity
    return SHA256.hash(data: Data(scoped.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

struct Failure: Error {
  let message: String
  var retry: Date?
  static let invalid = Failure(message: "Unexpected response")
  static func status(_ code: Int, management: Bool, after: String?, now: Date) -> Self {
    if code == 429 {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_US_POSIX")
      formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
      let date = after.flatMap { value in
        if let seconds = Double(value), seconds.isFinite { return now.addingTimeInterval(seconds) }
        return formatter.date(from: value)
      }
      return Self(
        message: "Rate limited",
        retry: max(now.addingTimeInterval(RefreshInterval.standard.seconds), date ?? now))
    }
    if management && [401, 403].contains(code) { return Self(message: "Management key rejected") }
    return Self(message: "\(management ? "Proxy" : "Provider") HTTP \(code)")
  }
}

enum Decode {
  typealias Object = [String: Any]
  static func object(_ data: Data) throws -> Object {
    guard let value = try? JSONSerialization.jsonObject(with: data) as? Object else {
      throw Failure.invalid
    }
    return value
  }

  static func credentials(_ data: Data) throws -> [Credential] {
    let root = try object(data)
    guard let files = (root["files"] ?? root["credentials"]) as? [Object] else {
      throw Failure.invalid
    }
    var seen = Set<String>()
    var result = [Credential]()
    for (position, file) in files.enumerated() where file["disabled"] as? Bool != true {
      if (file["disabled"] as? String)?.lowercased() == "true" { continue }
      let name =
        (file["provider"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? file["type"] as? String
        ?? "unknown"
      var provider =
        name.range(of: #"^[a-zA-Z0-9_-]{1,48}$"#, options: .regularExpression) == nil
        ? "unknown" : name.lowercased()
      provider = provider.replacingOccurrences(of: "_", with: "-")
      if ["grok", "x-ai"].contains(provider) { provider = "xai" }
      let international = provider == "kimi-ai"
      if international { provider = "kimi" }
      let raw = file["auth_index"] ?? file["authIndex"]
      guard let index = raw as? String ?? (raw as? Int).map(String.init), !index.isEmpty else {
        result.append(Credential(provider: provider, index: "", missingPosition: position))
        continue
      }
      var item = Credential(provider: provider, index: index)
      let records = [file, file["metadata"] as? Object, file["attributes"] as? Object].compactMap {
        $0
      }
      func field(_ keys: [String]) -> String? {
        for record in records {
          for key in keys { if let value = record[key] as? String, !value.isEmpty { return value } }
        }
        return nil
      }
      item.project = field(["project_id", "projectId", "gemini_virtual_project"])
      item.userID = field(["sub", "subject", "user_id", "userId"])
      item.international = international
      if provider == "claude" {
        item.plan = claudePlan(file["rate_limit_tier"] as? String)
      }
      item.supportsQuota = file["supports_quota"] as? Bool == true
      item.observation = observation(file["quota"], provider: provider)
      if let plugin = (file["quota_plugin_id"] ?? file["quotaPluginId"]) as? String,
        plugin.range(of: #"^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$"#, options: .regularExpression) != nil
      {
        item.plugin = plugin
      }
      if seen.insert(item.id).inserted { result.append(item) }
    }
    return result.sorted { ($0.provider, $0.id) < ($1.provider, $1.id) }
  }

  static func number(_ value: Any?) -> Double? {
    if let n = value as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
    let n = (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
    return n?.isFinite == true ? n : nil
  }

  static func envelope(_ data: Data, provider: String, now: Date) throws -> Usage {
    try usage(payload(data, now: now), provider: provider, now: now)
  }

  static func payload(_ data: Data, now: Date = .now) throws -> Object {
    let root = try object(data)
    guard let code = root["status_code"] as? Int else { throw Failure.invalid }
    guard (200...299).contains(code) else {
      let headers = root["header"] as? Object
      let value = headers?.first { $0.key.lowercased() == "retry-after" }?.value
      throw Failure.status(
        code, management: false, after: (value as? [String])?.first ?? value as? String, now: now)
    }
    let body: Object
    if let string = root["body"] as? String {
      body = try object(Data(string.utf8))
    } else if let dict = root["body"] as? Object {
      body = dict
    } else {
      throw Failure.invalid
    }
    return body
  }
  static func usage(_ body: Object, provider: String, now: Date) throws -> Usage {
    var usage: Usage
    switch provider {
    case "claude": usage = claude(body)
    case "codex": usage = codex(body, now)
    case "xai": usage = xai(body)
    case "kimi": usage = kimi(body, now)
    case "devin": usage = devin(body)
    default: usage = grouped(body)
    }
    if let plan = body["plan_type"] as? String, !plan.isEmpty {
      usage.plan = plan == "prolite" ? "Pro Lite" : plan.capitalized
    }
    guard !usage.windows.isEmpty || !usage.notes.isEmpty || usage.resetSummary != nil else {
      throw Failure(message: "No quota reported")
    }
    return usage
  }

  static func claudePlan(_ tier: String?) -> String? {
    guard let tier else { return nil }
    if tier.hasSuffix("claude_max_20x") { return "Max 20×" }
    if tier.hasSuffix("claude_max_5x") { return "Max 5×" }
    if tier.hasSuffix("claude_pro") { return "Pro" }
    return nil
  }

  static func claude(_ body: Object) -> Usage {
    var usage = Usage()
    func append(_ label: String, _ item: Object, scoped: Bool) {
      guard let used = number(item["percent"] ?? item["utilization"]) else { return }
      let reset = (item["resets_at"] as? String).flatMap {
        (try? Date($0, strategy: .iso8601))
          ?? (try? Date($0, strategy: .iso8601.time(includingFractionalSeconds: true)))
      }
      usage.windows.append(WindowLimit(label: label, used: used, reset: reset, scoped: scoped))
    }
    for item in body["limits"] as? [Object] ?? [] {
      let kind = item["kind"] as? String ?? "usage"
      let model = (item["scope"] as? Object)?["model"] as? Object
      switch kind {
      case "session": append("5 hours", item, scoped: false)
      case "weekly_all": append("Weekly", item, scoped: false)
      case "weekly_scoped":
        append("Weekly · " + (model?["display_name"] as? String ?? "Scoped"), item, scoped: true)
      default: append(kind.replacingOccurrences(of: "_", with: " ").capitalized, item, scoped: true)
      }
    }
    do {
      for key in body.keys.sorted() where key == "five_hour" || key.hasPrefix("seven_day") {
        let scoped = key.hasPrefix("seven_day_")
        let suffix = scoped ? " · " + key.dropFirst(10).capitalized : ""
        let label = key == "five_hour" ? "5 hours" : "Weekly" + suffix
        if !usage.windows.contains(where: { $0.label.lowercased() == label.lowercased() }) {
          append(label, body[key] as? Object ?? [:], scoped: scoped)
        }
      }
    }
    for key in body.keys.sorted()
    where key != "extra_usage" && !key.hasPrefix("seven_day") && key != "five_hour" {
      guard let item = body[key] as? Object, item["resets_at"] != nil else { continue }
      let label =
        key == "iguana_necktie"
        ? "Weekly · Fable" : key.replacingOccurrences(of: "_", with: " ").capitalized
      if !usage.windows.contains(where: { $0.label.hasPrefix(label) }) {
        append(label, item, scoped: true)
      }
      if let remaining = number(item["remaining_dollars"]) {
        usage.notes.append(label + " · " + dollars(remaining) + " left")
      }
    }
    if let extra = body["extra_usage"] as? Object {
      let status: String?
      if extra["disabled_reason"] as? String == "out_of_credits" {
        status = "Out of credits"
      } else if extra["spend_limit_reached"] as? Bool == true {
        status = "Spending cap reached"
      } else {
        status = extra["is_enabled"] as? Bool == false ? "Extra usage disabled" : nil
      }
      usage.extraSpend = ExtraSpend(
        number(extra["used_credits"]), cap: number(extra["monthly_limit"]),
        currency: extra["currency"] as? String ?? "USD", status: status)
    }
    return usage
  }

  static func codex(_ body: Object, _ now: Date) -> Usage {
    var usage = Usage()
    func add(_ limits: Any?, _ name: String? = nil) {
      guard let limits = limits as? Object else { return }
      for key in ["primary_window", "secondary_window"] {
        guard let w = limits[key] as? Object, let used = number(w["used_percent"]) else { continue }
        let reset =
          number(w["reset_at"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
          ?? number(w["reset_after_seconds"]).map(now.addingTimeInterval)
        let duration: String
        switch number(w["limit_window_seconds"]) {
        case 18000: duration = "5 hours"
        case 86400: duration = "Daily"
        case 604800: duration = "Weekly"
        case let seconds?:
          duration = Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated))
        default: duration = key == "primary_window" ? "Primary" : "Secondary"
        }
        usage.windows.append(
          WindowLimit(
            label: name.map { $0 + " · " + duration } ?? duration, used: used, reset: reset,
            scoped: name != nil))
      }
    }
    add(body["rate_limit"])
    add(body["code_review_rate_limit"], "Code review")
    for item in body["additional_rate_limits"] as? [Object] ?? [] {
      add(
        item["rate_limit"],
        item["limit_name"] as? String ?? item["metered_feature"] as? String ?? "Additional")
    }
    if let credits = body["credits"] as? Object {
      if credits["unlimited"] as? Bool == true {
        usage.notes.append("Unlimited credits")
      } else if let balance = number(credits["balance"]) {
        usage.notes.append(
          "\(balance.formatted(.number.precision(.fractionLength(0...2)))) credits")
      }
    }
    if let resets = body["rate_limit_reset_credits"] as? Object,
      let count = number(resets["available_count"])
    {
      let ready = number(resets["applicable_available_count"]) ?? 0
      usage.applicableResets = ready
      usage.resetSummary =
        "\(count.formatted()) reset\(count == 1 ? "" : "s")"
        + (ready > 0 ? " · \(ready.formatted()) usable now" : count > 0 ? " banked" : " available")
    }
    return usage
  }

  static func router(_ data: Data) throws -> Usage {
    guard let values = try object(data)["data"] as? Object,
      let total = number(values["total_credits"]),
      let spent = number(values["total_usage"]), (total - spent).isFinite
    else { throw Failure.invalid }
    return Usage(balance: total - spent)
  }
}
func dollars(_ value: Double) -> String {
  value.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
}
