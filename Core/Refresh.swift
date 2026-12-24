import Foundation

protocol Source: Sendable {
  func discover() async throws -> [Credential]
  func fetch(_ credential: Credential) async throws -> Usage
}

extension Snapshot {
  func refreshed(using source: any Source, now: Date = .now) async -> Snapshot {
    var next = valid(at: now)
    if let retry, retry > now { return next }
    next.checked = now
    let items: [Credential]
    do {
      items = try await source.discover()
      next.issue = nil
      next.retry = nil
    } catch {
      next.issue = (error as? Failure)?.message ?? "Cannot reach proxy"
      next.retry = (error as? Failure)?.retry
      for i in next.accounts.indices where next.accounts[i].usage != nil {
        next.accounts[i].issue = "Discovery failed"
      }
      return next
    }
    let previous = Dictionary(uniqueKeysWithValues: next.accounts.map { ($0.id, $0) })
    next.accounts = items.map { previous[$0.id] ?? Account(id: $0.id, provider: $0.provider) }
    await withTaskGroup(of: (Int, Account).self) { group in
      var active = 0
      for (i, item) in items.enumerated() {
        if active == 4, let (index, row) = await group.next() {
          next.accounts[index] = row
          active -= 1
        }
        let old = next.accounts[i]
        if item.missingPosition != nil {
          next.accounts[i].issue = "Missing auth index"
          continue
        }
        if let retry = old.retry, retry > now { continue }
        group.addTask {
          var row = old
          do {
            var request = item
            if let observation = request.observation {
              // Claude's reset request also returns model limits. Other providers need full coverage.
              let previous =
                old.usage?.windows.filter { item.provider != "claude" || !$0.scoped } ?? []
              if (observation.observedAt ?? .distantPast) < (old.fetched ?? .distantPast)
                || !Set(previous.map(\.label)).isSubset(of: observation.windows.map(\.label))
              {
                request.observation = nil
              }
            }
            let usage = try await source.fetch(request)
            row.usage = usage
            row.fetched = usage.observedAt ?? now
            row.issue = nil
            row.retry = row.usage?.retry
          } catch {
            row.issue = (error as? Failure)?.message ?? "Connection failed"
            row.retry = (error as? Failure)?.retry
          }
          return (i, row)
        }
        active += 1
      }
      for await (index, row) in group { next.accounts[index] = row }
    }
    return next
  }
}

struct RefreshInterval: Equatable, Sendable {
  static let minimum = 4
  // Readings expire after 24 hours and count as fresh for two intervals.
  static let maximum = 720
  static let standard = RefreshInterval(minutes: 10)
  let minutes: Int
  var seconds: TimeInterval { Double(minutes) * 60 }

  init(minutes: Int) {
    self.minutes = min(Self.maximum, max(Self.minimum, minutes))
  }

  func isDue(_ snapshot: Snapshot, at now: Date) -> Bool {
    if let retry = snapshot.retry, retry > now { return false }
    guard let checked = snapshot.checked else { return true }
    return now.timeIntervalSince(checked) >= seconds
  }
}
