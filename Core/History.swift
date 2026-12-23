import Foundation
import SQLite3

struct Sample: Identifiable, Sendable {
  let date: Date
  let used: Double
  let reset: Date?
  var id: Date { date }
  func early(after old: Sample) -> Bool {
    guard let expected = old.reset, date > old.date, date < expected.addingTimeInterval(-120) else {
      return false
    }
    return old.used - used >= 1
  }
}

struct EarlyReset: Codable, Equatable, Sendable {
  let target: QuotaTarget
  let date: Date
  let before: Double
  let after: Double

  var change: String {
    [before, after].map { $0.formatted(.number.precision(.fractionLength(0...1))) + "%" }
      .joined(separator: " → ")
  }

  static func detected(_ samples: [Sample], target: QuotaTarget, checked: Date) -> Self? {
    guard let last = samples.last, last.date.timeIntervalSince1970 == checked.timeIntervalSince1970,
      let previous = samples.dropLast().last, last.early(after: previous)
    else { return nil }
    return Self(target: target, date: checked, before: previous.used, after: last.used)
  }
}

actor History {
  static let shared = History()
  private let location: URL
  init(location: URL = URL.applicationSupportDirectory.appending(path: "QuotaBuoy/history.sqlite"))
  {
    self.location = location
  }
  private func database<T>(_ action: (OpaquePointer) throws -> T) throws -> T {
    try FileManager.default.createDirectory(
      at: location.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    var handle: OpaquePointer?
    let status = sqlite3_open(location.path, &handle)
    defer { sqlite3_close(handle) }
    guard status == SQLITE_OK, let db = handle else {
      throw Failure(message: "Cannot open history")
    }
    try execute(
      db,
      "CREATE TABLE IF NOT EXISTS samples (account TEXT, label TEXT, time REAL, used REAL, reset REAL, PRIMARY KEY(account,label,time)) WITHOUT ROWID"
    )
    return try action(db)
  }
  private func execute(_ db: OpaquePointer, _ sql: String) throws {
    guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
      throw Failure(message: "History write failed")
    }
  }
  private func statement(_ db: OpaquePointer, _ sql: String) throws -> OpaquePointer {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
      throw Failure(message: "History query failed")
    }
    return stmt
  }
  private func bind(_ stmt: OpaquePointer, _ account: String, _ label: String) {
    let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    sqlite3_bind_text(stmt, 1, account, -1, copy)
    sqlite3_bind_text(stmt, 2, label, -1, copy)
  }
  @discardableResult
  func record(_ snapshot: Snapshot, now: Date = .now) throws -> Set<QuotaTarget> {
    var inserted = Set<QuotaTarget>()
    try database { db in
      try execute(db, "BEGIN")
      try execute(db, "DELETE FROM samples WHERE time < \(now.timeIntervalSince1970 - 90*86400)")
      let stmt = try statement(db, "INSERT OR IGNORE INTO samples VALUES (?,?,?,?,?)")
      defer { sqlite3_finalize(stmt) }
      for account in snapshot.accounts where account.issue == nil {
        guard let date = account.fetched,
          date == snapshot.checked || date == account.usage?.observedAt
        else { continue }
        for window in account.usage?.windows ?? [] {
          sqlite3_reset(stmt)
          bind(stmt, account.id, window.label)
          sqlite3_bind_double(stmt, 3, date.timeIntervalSince1970)
          sqlite3_bind_double(stmt, 4, window.used)
          if let reset = window.reset {
            sqlite3_bind_double(stmt, 5, reset.timeIntervalSince1970)
          } else {
            sqlite3_bind_null(stmt, 5)
          }
          guard sqlite3_step(stmt) == SQLITE_DONE else {
            throw Failure(message: "Sample write failed")
          }
          if sqlite3_changes(db) > 0 {
            inserted.insert(QuotaTarget(account: account.id, label: window.label))
          }
        }
      }
      try execute(db, "COMMIT")
    }
    return inserted
  }
  func samples(_ account: String, _ label: String, since: Date) throws -> [Sample] {
    try database { db in
      let stmt = try statement(
        db,
        "SELECT time,used,reset FROM samples WHERE account=? AND label=? AND time>=? ORDER BY time")
      defer { sqlite3_finalize(stmt) }
      bind(stmt, account, label)
      sqlite3_bind_double(stmt, 3, since.timeIntervalSince1970)
      var rows: [Sample] = []
      while true {
        switch sqlite3_step(stmt) {
        case SQLITE_ROW:
          let reset =
            sqlite3_column_type(stmt, 2) == SQLITE_NULL
            ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
          rows.append(
            Sample(
              date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)),
              used: sqlite3_column_double(stmt, 1), reset: reset))
        case SQLITE_DONE: return rows
        default: throw Failure(message: "History read failed")
        }
      }
    }
  }
}

extension WindowLimit {
  // The slower of two overlapping rates must still predict a shortfall.
  func forecast(_ samples: [Sample], at now: Date) -> Pace? {
    guard let duration, let cycle = cycle(at: now), used > 0, used < 100,
      let last = samples.last, abs(last.date.timeIntervalSince(now)) < 1, last.used == used
    else { return nil }
    let span = min(duration / 3, 172800)
    let start = now.addingTimeInterval(-span)
    let rows = samples.drop { $0.date < start }
    guard rows.count >= 9, let first = rows.first, first.date >= cycle.lowerBound,
      now.timeIntervalSince(first.date) >= span * 0.9
    else { return nil }
    let tolerance = max(720, span / 12)
    for row in rows {
      guard let end = row.reset, abs(end.timeIntervalSince(cycle.upperBound)) < 120 else {
        return nil
      }
    }
    for (a, b) in zip(rows, rows.dropFirst()) {
      if b.date.timeIntervalSince(a.date) > tolerance || b.used < a.used { return nil }
    }
    guard let mid = rows.first(where: { now.timeIntervalSince($0.date) <= span / 2 }) else {
      return nil
    }
    let elapsed = now.timeIntervalSince(first.date)
    let full = (used - first.used) / elapsed
    let recent = (used - mid.used) / now.timeIntervalSince(mid.date)
    guard used - first.used >= 1, recent > 0, recent.isFinite, (0.65...1.35).contains(recent / full)
    else { return nil }
    let end = now.addingTimeInterval((100 - used) / min(full, recent))
    guard cycle.upperBound.timeIntervalSince(end) > min(1800, duration * 0.05) else { return nil }
    return Pace(observed: elapsed, consumed: used - first.used, exhaustion: end)
  }
}

extension History {
  func measured(_ snapshot: Snapshot) throws -> (Snapshot, [EarlyReset]) {
    let inserted = try record(snapshot)
    var copy = snapshot
    var resets: [EarlyReset] = []
    for i in copy.accounts.indices {
      let account = copy.accounts[i]
      guard let date = account.fetched, date == copy.checked || date == account.usage?.observedAt,
        account.issue == nil,
        var usage = account.usage
      else { continue }
      for j in usage.windows.indices {
        let limit = usage.windows[j]
        let points = try samples(account.id, limit.label, since: date.addingTimeInterval(-172800))
        let target = QuotaTarget(account: account.id, label: limit.label)
        if inserted.contains(target),
          let reset = EarlyReset.detected(points, target: target, checked: date)
        {
          resets.append(reset)
        }
        usage.windows[j].pace = limit.forecast(points, at: date)
      }
      copy.accounts[i].usage = usage
    }
    return (copy, resets)
  }
}
