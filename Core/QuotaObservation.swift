import Foundation

extension Credential {
  var hasRelay: Bool {
    ["claude", "codex", "antigravity", "xai", "devin", "kimi"].contains(provider)
  }

  func quotaPath(v8: Bool) -> String? {
    if v8, let plugin { return "plugins/\(plugin)/quota" }
    return !v8 && supportsQuota ? "quota/fetch" : nil
  }

  func recentObservation(at now: Date) -> Usage? {
    guard let observation, let date = observation.observedAt,
      (0...900).contains(now.timeIntervalSince(date)),
      observation.windows.allSatisfy({ ($0.reset ?? .distantFuture) > now })
    else { return nil }
    return observation
  }
}

extension Decode {
  // Only credential-level signals represent account windows. Model signals can overlap.
  static func observation(_ value: Any?, provider: String) -> Usage? {
    guard let quota = value as? Object, let observed = date(quota["observed_at"]),
      let headers = quota["signals"] as? [String: String]
    else { return nil }
    var fields: [String: String] = [:]
    for (name, value) in headers {
      guard fields.updateValue(value, forKey: name.lowercased()) == nil else { return nil }
    }
    var result = Usage()
    switch provider {
    case "claude":
      for (suffix, label) in [("5h", "5 hours"), ("7d", "Weekly")] {
        let prefix = "anthropic-ratelimit-unified-" + suffix
        guard let fraction = number(fields[prefix + "-utilization"]), (0...1).contains(fraction)
        else { continue }
        result.windows.append(
          WindowLimit(label: label, used: fraction * 100, reset: date(fields[prefix + "-reset"])))
      }
    case "devin":
      for span in ["daily", "weekly"] {
        guard let left = number(fields[span + "_quota_remaining_percent"]), (0...100).contains(left)
        else { continue }
        result.windows.append(
          WindowLimit(
            label: span.capitalized, used: 100 - left,
            reset: date(fields[span + "_quota_reset_at"])))
      }
    case "codex":
      var limits: [String: Object] = [:]
      for key in fields.keys.sorted()
      where key.hasPrefix("x-codex-") && key.hasSuffix("-used-percent") {
        let prefix = String(key.dropLast("-used-percent".count))
        guard let slot = ["primary", "secondary"].first(where: { prefix.hasSuffix("-" + $0) }),
          let used = number(fields[key]), (0...100).contains(used),
          let minutes = number(fields[prefix + "-window-minutes"]), (1...525600).contains(minutes)
        else { continue }
        let group = String(prefix.dropFirst("x-codex".count).dropLast(slot.count + 1))
        var window: Object = ["used_percent": used, "limit_window_seconds": minutes * 60]
        if let reset = date(fields[prefix + "-reset-at"]) {
          window["reset_at"] = reset.timeIntervalSince1970
        } else if let delta = number(fields[prefix + "-reset-after-seconds"]),
          (0...31_536_000).contains(delta)
        {
          window["reset_after_seconds"] = delta
        }
        limits[group, default: [:]][slot + "_window"] = window
      }
      var body: Object = [:]
      body["rate_limit"] = limits.removeValue(forKey: "")
      body["code_review_rate_limit"] = limits.removeValue(forKey: "-code-review")
      body["additional_rate_limits"] = limits.keys.sorted().map { key -> Object in
        let name =
          fields["x-codex" + key + "-limit-name"]
          ?? String(key.dropFirst()).replacingOccurrences(of: "additional-", with: "")
        return ["limit_name": name, "rate_limit": limits[key] ?? [:]]
      }
      result = codex(body, observed)
      result.plan = fields["x-codex-plan-type"]?.capitalized
      if let balance = number(fields["x-codex-credits-balance"]) {
        result.notes.append(balance.formatted() + " credits")
      }
    default: return nil
    }
    guard result.windows.contains(where: { !$0.scoped }),
      Set(result.windows.map(\.label)).count == result.windows.count
    else { return nil }
    result.observedAt = observed
    return result
  }
}
