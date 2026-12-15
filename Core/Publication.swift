import Foundation

@MainActor protocol MirrorTransport: AnyObject {
  func identity() async throws -> String
  func fetch() async throws -> Data?
  func subscribe() async throws
  // Compare against the record fetched by this instance. nil clears the payload.
  func replace(_ data: Data?) async throws
}

struct Publication: Codable {
  var source = UUID().uuidString
  var owner: String?
  var revision = 0
  var uploaded: Date?
  var enabled = false
  var deleting = false

  @MainActor func publish(
    _ input: Mirror?, via cloud: any MirrorTransport, replacing: String? = nil,
    active: () -> Bool
  ) async throws -> Self {
    var next = self
    let user = try await cloud.identity()
    guard owner == user, active() else { throw MirrorError.changed }
    let remote = try await cloud.fetch().map { try Mirror.decode($0, now: .now) }
    guard active(), try await cloud.identity() == user, active() else { throw MirrorError.changed }
    if let remote, remote.sourceID != source {
      guard !deleting, replacing == remote.sourceID else { throw MirrorError.conflict }
    } else if remote == nil && revision > 0 && !deleting {
      throw MirrorError.removed
    }
    if deleting {
      if remote != nil { try await cloud.replace(nil) }
      guard active() else { throw MirrorError.changed }
      return Publication()
    }
    guard enabled, var input, input.sourceID == source else { throw MirrorError.invalid }
    if let remote, remote.sourceID == source {
      next.revision = max(revision, remote.revision)
      var comparison = remote
      comparison.publishedAt = input.publishedAt
      comparison.revision = input.revision
      if try comparison.encoded(now: .now) == input.encoded(now: .now) || comparison == input {
        next.uploaded = remote.publishedAt
        return next
      }
    }
    input.revision = next.revision + 1
    input.publishedAt = .now
    try await cloud.replace(input.encoded(now: .now))
    guard active() else { throw MirrorError.changed }
    next.revision = input.revision
    next.uploaded = input.publishedAt
    return next
  }
}
