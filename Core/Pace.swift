import Foundation

struct DisplayOptions: Codable, Equatable, Sendable {
  var remaining = false
  var markers = true
  var estimates = true
  var reminders = true
  var leadHours = 24
  var interval: TimeInterval = 600
  var lead: TimeInterval { Double(leadHours) * 3600 }
  var freshness: TimeInterval { max(900, interval * 2) }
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

struct QuotaTarget: Hashable, Sendable {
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

  func firstRisk(_ now: Date, options: DisplayOptions) -> Reading? {
    readings.filter {
      $0.account.fresh(now, options) && $0.limit.risk(at: now, options: options) != nil
    }.min {
      ($0.limit.pace?.exhaustion ?? .distantFuture) < ($1.limit.pace?.exhaustion ?? .distantFuture)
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
