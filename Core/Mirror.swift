import Foundation

enum MirrorError: Error, Equatable {
  case invalid, upgrade, overflow, conflict, signedOut, restricted, unavailable, changed, removed
  case retry(TimeInterval)
}

struct Mirror: Codable, Equatable, Sendable {
  enum Mode: String, Codable { case used, remaining }
  enum Status: String, Codable { case ok, cached, unavailable }
  struct Limit: Codable, Equatable, Identifiable {
    var id: String
    var label: String
    var periodSeconds: Int?
    var used: Double
    var resetAt: Date?
  }
  struct Reset: Codable, Equatable {
    var count: Int
    var expiresAt: Date?
    var paused: Bool
  }
  struct Row: Codable, Equatable, Identifiable {
    var id: String
    var provider: String
    var fetchedAt: Date?
    var status: Status
    var windows: [Limit]
    var grants: [Reset]
    var alias: String?
  }
  var version = 1
  var sourceID: String
  var revision: Int
  var publishedAt: Date
  var intervalSeconds: Int
  var display: Mode
  var primary: [String]
  var overview: [String]
  var accounts: [Row]

  static let providers = [
    "claude", "codex", "antigravity", "xai", "kimi", "devin", "gemini", "copilot", "github-copilot",
    "muse", "other",
  ]
  static let labels = [
    "Weekly", "Daily", "Monthly", "5 hours", "Weekly · Fable", "Weekly · Sonnet", "Weekly · Opus",
    "Gemini · Weekly", "Gemini · 5 hours", "Claude and GPT · Weekly", "Claude and GPT · 5 hours",
    "Spark · Daily", "Quota",
  ]
  static let maxBytes = 256 * 1024
  static func validID(_ id: String) -> Bool {
    !id.isEmpty && id.utf8.count <= 96
      && id.utf8.allSatisfy {
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45
          || $0 == 95
      }
  }
  static func decode(_ data: Data, now: Date) throws -> Self {
    guard data.count <= maxBytes else { throw MirrorError.overflow }
    struct Header: Decodable { let version: Int }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    guard try decoder.decode(Header.self, from: data).version == 1 else {
      throw MirrorError.upgrade
    }
    let m = try decoder.decode(Self.self, from: data)
    try m.validate(now)
    return m
  }
  func encoded(now: Date) throws -> Data {
    try validate(now)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = .sortedKeys
    let data = try encoder.encode(self)
    guard data.count <= Self.maxBytes else { throw MirrorError.overflow }
    return data
  }
  private func validate(_ now: Date) throws {
    func unique(_ ids: [String]) -> Bool {
      Set(ids).count == ids.count && ids.allSatisfy(Self.validID)
    }
    guard version == 1, Self.validID(sourceID), revision > 0, revision < Int.max,
      publishedAt <= now + 300, (1...86400).contains(intervalSeconds),
      unique(primary), unique(overview), unique(accounts.map(\.id)),
      unique(accounts.flatMap { $0.windows.map(\.id) })
    else { throw MirrorError.invalid }
    for row in accounts {
      guard Self.providers.contains(row.provider),
        row.alias.map(AccountAlias.valid) ?? true,
        (row.fetchedAt ?? .distantPast) <= min(now, publishedAt) + 300,
        (row.fetchedAt != nil && row.status != .unavailable)
          || (row.windows.isEmpty && row.grants.isEmpty),
        row.windows.allSatisfy({
          Self.labels.contains($0.label) && (0...100).contains($0.used)
            && (1...31_536_000).contains($0.periodSeconds ?? 1)
        }),
        row.grants.allSatisfy({ (1...1_000_000).contains($0.count) })
      else { throw MirrorError.invalid }
    }
  }

  struct Item: Identifiable, Sendable {
    let row: Row
    let limit: Limit
    let name: String
    let stale: Bool
    let due: Bool
    var id: String { limit.id }
    func amount(_ left: Bool) -> Double? { due ? nil : (left ? 100 - limit.used : limit.used) }
  }

  func name(_ row: Row) -> String {
    let title =
      ["xai": "xAI", "github-copilot": "Copilot"][row.provider] ?? row.provider.capitalized
    let peers = accounts.filter { $0.provider == row.provider && $0.id != row.id }
    if let alias = row.alias { return title + " · " + alias }
    guard !peers.isEmpty else { return title }
    var n = 4
    while n < row.id.count && peers.contains(where: { $0.id.prefix(n) == row.id.prefix(n) }) {
      n += 1
    }
    return title + " · " + row.id.prefix(n)
  }
  func stale(_ row: Row, _ date: Date) -> Bool {
    row.status != .ok
      || date.timeIntervalSince(row.fetchedAt ?? .distantPast)
        > max(900, Double(intervalSeconds) * 2)
  }
  func pruned(_ date: Date) -> Self {
    var copy = self
    for i in accounts.indices {
      if date.timeIntervalSince(accounts[i].fetchedAt ?? .distantPast) >= 86400 {
        copy.accounts[i].status = .unavailable
        copy.accounts[i].windows = []
        copy.accounts[i].grants = []
      } else {
        copy.accounts[i].grants.removeAll { ($0.expiresAt ?? .distantFuture) <= date }
      }
    }
    return copy
  }
  func items(_ date: Date) -> [Item] {
    pruned(date).accounts.flatMap { row in
      row.windows.map {
        Item(
          row: row, limit: $0, name: name(row), stale: stale(row, date),
          due: ($0.resetAt ?? .distantFuture) <= date)
      }
    }
  }
  func resets(_ date: Date) -> [(Row, Reset)] {
    pruned(date).accounts.flatMap { row in row.grants.map { (row, $0) } }.sorted {
      ($0.1.expiresAt ?? .distantFuture) < ($1.1.expiresAt ?? .distantFuture)
    }
  }
  func slots(_ choices: [String?], large: Bool, at date: Date) -> [String] {
    var taken = Set(choices.compactMap { $0 })
    var auto = (primary + (large && !primary.isEmpty ? overview : [])).filter {
      taken.insert($0).inserted
    }
    .makeIterator()
    let ids = choices.compactMap { $0 ?? auto.next() }
    guard large else { return ids }
    let groups = Dictionary(uniqueKeysWithValues: items(date).map { ($0.id, $0.row.provider) })
    var order = [String]()
    for id in ids {
      let key = groups[id] ?? id
      if !order.contains(key) { order.append(key) }
    }
    return order.flatMap { key in ids.filter { (groups[$0] ?? $0) == key } }
  }
  func deadlines(after now: Date) -> [Date] {
    var dates = Set<Date>()
    for row in accounts {
      guard let time = row.fetchedAt, time + 86400 > now else { continue }
      dates.insert(time + 86400)
      dates.insert(time + max(900, Double(intervalSeconds) * 2) + 1)
      for date in row.windows.compactMap(\.resetAt) { dates.insert(date) }
      for date in row.grants.compactMap(\.expiresAt) {
        dates.formUnion([date - 86400, date - 3600, date])
      }
    }
    return dates.filter { $0 > now && $0 <= now + 86700 }.sorted()
  }
}

enum PhoneRoute: Hashable {
  case all, expiry
  case detail(String)
  case unavailable
  init(_ url: URL) {
    self = .unavailable
    guard url.scheme == "quotabuoy", let host = url.host else { return }
    if url.absoluteString == "quotabuoy://expiry" { self = .expiry }
    if url.absoluteString == "quotabuoy://all" { self = .all }
    let id = url.lastPathComponent
    if host == "limit", Mirror.validID(id), url.absoluteString == "quotabuoy://limit/" + id {
      self = .detail(id)
    }
  }
}
