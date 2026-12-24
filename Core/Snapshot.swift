import Foundation

struct WindowLimit: Codable, Equatable, Sendable {
  let label: String
  let used: Double
  var reset: Date?
  var scoped = false
  var pace: Pace?
}

// Billing totals can survive a quota refill or the provider disabling further spend.
struct ExtraSpend: Codable, Equatable, Sendable {
  let cents: Double
  let cap: Double?
  let currency: String
  let status: String?

  init?(_ amount: Double?, cap: Double?, currency: String, status: String?) {
    guard let amount, amount.isFinite, amount > 0 else { return nil }
    cents = amount
    self.cap = cap.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    self.currency = currency
    self.status = status
  }

  var percent: Double? { cap.map { cents / $0 * 100 } }
}

struct Usage: Codable, Equatable, Sendable {
  var windows: [WindowLimit] = []
  var plan: String?
  var notes: [String] = []
  var balance: Double?
  var grants: [Grant]?
  var resetSummary: String?
  var applicableResets: Double?
  var grantIssue: String?
  var extraSpend: ExtraSpend?
  var observedAt: Date?
  var retry: Date?
}

struct Account: Identifiable, Codable, Equatable, Sendable {
  let id: String
  let provider: String
  var usage: Usage?
  var fetched: Date?
  var issue: String?
  var retry: Date?

  var title: String {
    switch provider {
    case "claude": "Claude"
    case "codex": "Codex"
    case "xai": "xAI"
    case "antigravity": "Antigravity"
    case "openrouter-direct": "OpenRouter"
    case "openai": "OpenAI"
    case "openai-compatibility": "OpenAI compatible"
    case "github-copilot": "Copilot"
    case "deepseek": "DeepSeek"
    case "minimax": "MiniMax"
    case "glm": "GLM"
    case "iflow": "iFlow"
    default: provider.replacingOccurrences(of: "-", with: " ").capitalized
    }
  }

  func valid(at now: Date) -> Self {
    var copy = self
    if let fetched, now.timeIntervalSince(fetched) >= 86400 {
      copy.usage = nil
      copy.fetched = nil
      copy.issue = issue ?? "Snapshot expired"
    }
    return copy
  }
}

struct Snapshot: Codable, Equatable, Sendable {
  var accounts: [Account] = []
  var issue: String?
  var retry: Date?
  var checked: Date?
  var connectionID: String?

  func valid(at now: Date) -> Self {
    var copy = self
    copy.accounts = accounts.map { $0.valid(at: now) }
    return copy
  }

  var windows: [WindowLimit] { accounts.flatMap { $0.usage?.windows ?? [] } }

}

extension Snapshot {
  func changedContent(from other: Self) -> Bool {
    func content(_ snapshot: Self) -> [Account] {
      snapshot.accounts.map {
        var copy = $0
        copy.fetched = nil
        copy.retry = nil
        return copy
      }
    }
    return issue != other.issue || content(self) != content(other)
  }
}

struct Grant: Codable, Equatable, Sendable {
  let count: Int
  let expires: Date?
  var label: String = "Manual reset"
  var paused = false
  func urgent(_ now: Date, lead: TimeInterval = 86400) -> Bool {
    guard let expires else { return false }
    return expires > now && expires.timeIntervalSince(now) <= lead
  }
}

extension Usage {
  mutating func merge(_ other: Usage) {
    extraSpend = extraSpend ?? other.extraSpend
    for w in other.windows where !windows.contains(where: { $0.label == w.label }) {
      windows.append(w)
    }
    for note in other.notes where !notes.contains(note) { notes.append(note) }
  }
}

extension WindowLimit {
  var displayName: String { Self.displayName(for: label) }
  static func displayName(for label: String) -> String {
    label.replacingOccurrences(of: "Five Hour Limit Remaining", with: "5 hours")
      .replacingOccurrences(of: "Weekly Limit Remaining", with: "Weekly")
      .replacingOccurrences(of: " Models · ", with: " · ", options: .caseInsensitive)
  }
}

extension Account {
  var displayOrder: Int {
    switch provider {
    case "claude": 0
    case "codex": 1
    case "antigravity": 2
    case "xai": 3
    default: 4
    }
  }
}

extension Usage {
  func activeGrants(at now: Date) -> [Grant] {
    (grants ?? []).filter { ($0.expires ?? .distantFuture) > now }
      .sorted { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
  }
}

extension WindowLimit {
  var remainingPercent: String {
    max(0, 100 - used).formatted(.number.precision(.fractionLength(0...1))) + "%"
  }
}

struct ProviderDial: Identifiable, Sendable {
  let id: String
  let title: String
  let primary: Reading?
  let secondary: Reading?
  let pins: OverviewPins?
  var peak: WindowLimit? { primary?.limit }
  let stale: Bool
  let order: Int
}

extension Snapshot {
  var providers: [ProviderDial] { providers(options: DisplayOptions()) }

  func providers(options: DisplayOptions) -> [ProviderDial] {
    let grouped = Dictionary(grouping: accounts, by: \.provider)
    return grouped.values.compactMap { group -> ProviderDial? in
      guard let first = group.first else { return nil }
      let windows = group.flatMap { account in
        (account.usage?.windows ?? []).map { Reading(account: account, limit: $0) }
      }
      let pins = options[pins: first.provider, connection: connectionID]
      let primary: Reading?
      if let pins {
        primary = windows.first { $0.target == pins.primary }
      } else {
        primary = windows.max {
          let lhs = $0.limit.weeklyPriority
          let rhs = $1.limit.weeklyPriority
          return lhs == rhs ? $0.limit.used < $1.limit.used : lhs < rhs
        }
      }
      let secondary = pins?.secondary.flatMap { target in windows.first { $0.target == target } }
      return ProviderDial(
        id: first.provider, title: first.title,
        primary: primary, secondary: secondary, pins: pins,
        stale: group.contains { $0.issue != nil } || (pins != nil && primary == nil)
          || (pins?.secondary != nil && secondary == nil),
        order: first.displayOrder)
    }.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
  }

  func menuDials(hidden: String, options: DisplayOptions = DisplayOptions()) -> [ProviderDial] {
    let excluded = Set(hidden.split(separator: ",").map(String.init))
    return providers(options: options).filter { !excluded.contains($0.id) }
  }
}

extension Snapshot {
  func scoped(to id: String?) -> Self {
    connectionID == id ? self : Snapshot(connectionID: id)
  }
}

extension ProviderDial {
  func subtitle(accounts: [Account], now: Date, remaining: Bool) -> String {
    let rows = accounts.filter { $0.provider == id }
    guard let account = rows.first else { return "" }
    if rows.count > 1 {
      return [peak?.displayName, "\(rows.count) accounts"].compactMap { $0 }.joined(
        separator: " · ")
    }
    guard let usage = account.usage else { return account.issue ?? "No quota reported" }
    guard let peak else {
      return usage.balance == nil ? usage.plan ?? "View details" : "Credit balance"
    }
    let name = peak.displayName
    if pins != nil { return name }
    if let secondary = usage.windows.first(where: { $0.scoped && $0 != peak }) {
      let scope = secondary.displayName.replacingOccurrences(
        of: name + " · ", with: "", options: .anchored)
      return name + " · " + scope + " "
        + (remaining ? secondary.remainingPercent : secondary.percent)
    }
    let count = usage.activeGrants(at: now).reduce(0) { $0 + $1.count }
    if count > 0 { return name + " · \(count) reset" + (count == 1 ? "" : "s") }
    if usage.windows.count == 1, let plan = usage.plan { return name + " · " + plan }
    return name
  }
}

extension WindowLimit {
  var weeklyPriority: Int {
    let name = displayName.lowercased()
    guard name.contains("week") || duration == 604800 else { return 0 }
    if scoped { return 1 }
    return name == "weekly" || name == "week" || name == "7d" ? 3 : 2
  }
}

extension Usage {
  func overviewSpend(at now: Date) -> ExtraSpend? {
    guard windows.contains(where: {
      !$0.scoped && $0.used >= 100 && ($0.reset ?? .distantFuture) > now
    }) else { return nil }
    return extraSpend
  }

  func chartWindow(selected label: String?) -> WindowLimit? {
    if let label, let selected = windows.first(where: { $0.label == label }) { return selected }
    let weekly = windows.filter { $0.weeklyPriority > 0 }
    return weekly.max { $0.weeklyPriority < $1.weeklyPriority }
      ?? windows.first { !$0.scoped }
      ?? windows.first
  }
}
