import Foundation

struct DisplayOptions: Codable, Equatable, Sendable {
  // Optional so older saved display settings decode without losing preferences.
  private(set) var overviewPins: [String: OverviewPins]?
  private(set) var aliases: [String: String]?
  private var collapsedGroups: Set<String>?
  var remaining = false
  var markers = true
  var estimates = true
  var reminders = true
  var leadHours = 24
  var interval: TimeInterval = 600
  var lead: TimeInterval { Double(leadHours) * 3600 }
  var freshness: TimeInterval { max(900, interval * 2) }

  // Before Swift 6.4 a private stored property makes the synthesized initializer private.
  init(remaining: Bool = false, leadHours: Int = 24) {
    self.remaining = remaining
    self.leadHours = leadHours
  }
}

struct Pace: Codable, Equatable, Sendable {
  let observed: TimeInterval
  let consumed: Double
  let exhaustion: Date
  var rounded: Date {
    Date(timeIntervalSince1970: (exhaustion.timeIntervalSince1970 / 900).rounded() * 900)
  }
}

extension WindowLimit {
  var duration: TimeInterval? {
    let parts = displayName.lowercased().components(separatedBy: " · ")
    if parts.contains("weekly") || parts.contains("week") || parts.contains("7d") { return 604800 }
    if parts.contains("daily") || parts.contains("24h") { return 86400 }
    if parts.contains("5 hours") || parts.contains("5h") { return 18000 }
    return nil
  }

  func cycle(at now: Date) -> ClosedRange<Date>? {
    guard let duration, let reset, reset > now else { return nil }
    let start = reset.addingTimeInterval(-duration)
    return start <= now ? start...reset : nil
  }

  func marker(at now: Date, options: DisplayOptions) -> Double? {
    guard options.markers, let cycle = cycle(at: now), let duration else { return nil }
    let left = cycle.upperBound.timeIntervalSince(now) / duration
    return options.remaining ? left : 1 - left
  }

  func risk(at now: Date, options: DisplayOptions) -> Pace? {
    guard options.estimates, let cycle = cycle(at: now), let pace,
      pace.exhaustion > now, pace.exhaustion < cycle.upperBound
    else { return nil }
    return pace
  }
}

extension Account {
  func fresh(_ now: Date, _ options: DisplayOptions) -> Bool {
    guard issue == nil, let fetched else { return false }
    return (0...options.freshness).contains(now.timeIntervalSince(fetched))
  }
  var shortID: String { "#" + id.prefix(4).uppercased() }
}

struct QuotaTarget: Codable, Hashable, Sendable {
  let account: String
  let label: String
  var id: String { account + "/" + label }
}

struct Reading: Identifiable, Sendable {
  let account: Account
  let limit: WindowLimit
  var target: QuotaTarget { QuotaTarget(account: account.id, label: limit.label) }
  var id: String { target.id }
}

struct ResetEvent: Sendable {
  let account: Account
  let date: Date
  let grant: Grant?
  let window: WindowLimit?
}

extension Snapshot {
  var readings: [Reading] {
    accounts.flatMap { account in
      (account.usage?.windows ?? []).map { Reading(account: account, limit: $0) }
    }
  }

  func events(at now: Date) -> [ResetEvent] {
    var result: [ResetEvent] = []
    for account in accounts {
      guard let usage = account.usage else { continue }
      for grant in usage.activeGrants(at: now) where grant.count > 0 {
        if let date = grant.expires {
          result.append(ResetEvent(account: account, date: date, grant: grant, window: nil))
        }
      }
      for window in usage.windows {
        if let date = window.reset, date > now {
          result.append(ResetEvent(account: account, date: date, grant: nil, window: window))
        }
      }
    }
    return result.sorted { $0.date < $1.date }
  }
}

extension Reading {
  var detailURL: URL {
    URL(string: "sg.cutler.quotabuoy://window")!.appending(queryItems: [
      URLQueryItem(name: "id", value: id)
    ])
  }
}

extension Snapshot {
  func slots(_ pins: [String?]) -> [Reading?] {
    let all = readings
    var taken = Set(all.filter { pins.contains($0.id) }.map { $0.account.id })
    let ranked = all.sorted {
      $0.limit.used == $1.limit.used ? $0.id < $1.id : $0.limit.used > $1.limit.used
    }
    return pins.map { pin in
      if let pin { return all.first { $0.id == pin } }
      guard let next = ranked.first(where: { !taken.contains($0.account.id) }) else { return nil }
      taken.insert(next.account.id)
      return next
    }
  }
}

struct OverviewPins: Codable, Equatable, Sendable {
  let primary: QuotaTarget
  let secondary: QuotaTarget?

  init(_ primary: QuotaTarget, _ secondary: QuotaTarget? = nil) {
    self.primary = primary
    self.secondary = primary == secondary ? nil : secondary
  }

  static func toggling(_ target: QuotaTarget, in current: Self?) -> Self? {
    guard let current else { return Self(target) }
    if target == current.primary { return current.secondary.map { Self($0) } }
    if target == current.secondary { return Self(current.primary) }
    guard current.secondary == nil else { return current }
    return Self(current.primary, target)
  }

}

extension DisplayOptions {
  subscript(pins provider: String, connection connection: String?) -> OverviewPins? {
    get { overviewPins?[(connection ?? "local") + "/" + provider] }
    set {
      if overviewPins == nil { overviewPins = [:] }
      overviewPins?[(connection ?? "local") + "/" + provider] = newValue
    }
  }
}

extension DisplayOptions {
  subscript(alias account: Account, connection connection: String?) -> String? {
    get { aliases?[(connection ?? "local") + "/" + account.provider + "/" + account.id] }
    set {
      let key = (connection ?? "local") + "/" + account.provider + "/" + account.id
      if let newValue, !AccountAlias.valid(newValue) { return }
      if aliases == nil { aliases = [:] }
      aliases?[key] = newValue
    }
  }

  subscript(collapsed provider: String, connection connection: String?) -> Bool {
    get { collapsedGroups?.contains((connection ?? "local") + "/" + provider) == true }
    set {
      let key = (connection ?? "local") + "/" + provider
      if newValue {
        if collapsedGroups == nil { collapsedGroups = [] }
        collapsedGroups?.insert(key)
      } else {
        collapsedGroups?.remove(key)
      }
    }
  }
}

extension Snapshot {
  func accountCode(_ account: Account) -> String {
    let peers = accounts.filter { $0.provider == account.provider && $0.id != account.id }
    var n = 4
    while n < account.id.count && peers.contains(where: { $0.id.prefix(n) == account.id.prefix(n) })
    {
      n += 1
    }
    return "#" + account.id.prefix(n).uppercased()
  }

  func nickname(_ account: Account, _ options: DisplayOptions) -> String {
    options[alias: account, connection: connectionID] ?? accountCode(account)
  }

  func title(_ account: Account, _ options: DisplayOptions) -> String {
    if accounts.contains(where: { $0.provider == account.provider && $0.id != account.id })
      || options[alias: account, connection: connectionID] != nil
    {
      return account.title + " · " + nickname(account, options)
    }
    return account.title
  }
}

extension Account {
  func overviewTargets(_ pins: OverviewPins?) -> [QuotaTarget] {
    let pinned = [pins?.primary, pins?.secondary].compactMap { $0 }.filter { $0.account == id }
    if !pinned.isEmpty { return pinned }
    guard let limit = usage?.chartWindow(selected: nil) else { return [] }
    return [QuotaTarget(account: id, label: limit.label)]
  }
}
