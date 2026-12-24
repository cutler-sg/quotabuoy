import Foundation

enum Highlight: Identifiable, Sendable {
  case offline(String, Date?)
  case stale(Account)
  case risk(Reading)
  case expiry(Account, Date)
  case early(EarlyReset, Reading)
  case refill(Reading)

  var id: String {
    switch self {
    case .offline: "offline"
    case .stale(let account): "stale/" + account.id
    case .risk(let reading): "risk/" + reading.id
    case .expiry(let account, _): "expiry/" + account.id
    case .early(_, let reading): "early/" + reading.id
    case .refill(let reading): "refill/" + reading.id
    }
  }
}

extension Snapshot {
  /// Whether the failed connection notice already gives this account's reading time.
  func explains(_ account: Account) -> Bool {
    guard issue != nil, let date = account.fetched,
      let newest = accounts.compactMap(\.fetched).max()
    else { return false }
    return newest.timeIntervalSince(date) < 300
  }

  func highlights(
    at now: Date, options: DisplayOptions, dials: [ProviderDial],
    notices: [EarlyReset]
  ) -> [Highlight] {
    var result: [Highlight] = []
    // One failed connection makes every account stale. Report it once.
    if let issue {
      result.append(.offline(issue, accounts.compactMap(\.fetched).max()))
    } else {
      result = accounts.filter { !$0.fresh(now, options) }.map(Highlight.stale)
    }
    let live = readings.filter { $0.account.fresh(now, options) }
    let risks = live.filter {
      $0.limit.critical(now) || $0.limit.risk(at: now, options: options) != nil
    }
    .sorted {
      let a = $0.limit.risk(at: now, options: options)?.exhaustion ?? .distantFuture
      let b = $1.limit.risk(at: now, options: options)?.exhaustion ?? .distantFuture
      return a == b ? $0.limit.used > $1.limit.used : a < b
    }
    result += risks.map(Highlight.risk)
    let credit = events(at: now).first { $0.grant != nil && $0.account.fresh(now, options) }
    if let credit, credit.date.timeIntervalSince(now) <= options.lead {
      result.append(.expiry(credit.account, credit.date))
    }
    for event in notices where now.timeIntervalSince(event.date) < 86400 {
      if let reading = live.first(where: { $0.target == event.target }) {
        result.append(.early(event, reading))
      }
    }
    let primary = Set(dials.compactMap { $0.primary?.target })
    let flagged = Set(risks.map(\.target))
    let upcoming = live.filter { reading in
      (reading.limit.reset ?? .distantPast) > now && !flagged.contains(reading.target)
    }.sorted { ($0.limit.reset ?? .distantFuture) < ($1.limit.reset ?? .distantFuture) }
    let next = upcoming.first { primary.contains($0.target) }
    if let next {
      result.append(.refill(next))
    }
    // Include the other time horizon without repeating a shared weekly refill.
    let visible = Set(dials.map(\.id))
    if let other = upcoming.first(where: { reading in
      visible.contains(reading.account.provider)
        && (reading.limit.weeklyPriority > 0) != ((next?.limit.weeklyPriority ?? 1) > 0)
    }) {
      result.append(.refill(other))
    }
    if let credit, credit.date.timeIntervalSince(now) > options.lead {
      result.append(.expiry(credit.account, credit.date))
    }
    return result
  }
}
