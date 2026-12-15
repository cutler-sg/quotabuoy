@preconcurrency import CloudKit
import CryptoKit

@MainActor final class PrivateMirror: MirrorTransport {
  private lazy var container = CKContainer(identifier: "iCloud.sg.cutler.QuotaBuoy")
  private lazy var db = container.privateCloudDatabase
  private let zone = CKRecordZone(zoneName: "QuotaBuoyMirror")
  private var record: CKRecord?
  private var missingZone = false
  private(set) var fetchedSource: String?
  func identity() async throws -> String {
    #if targetEnvironment(simulator)
      throw MirrorError.unavailable
    #else
      #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
          let ids = SecTaskCopyValueForEntitlement(
            task, "com.apple.developer.icloud-container-identifiers" as CFString, nil) as? [String],
          ids.contains("iCloud.sg.cutler.QuotaBuoy")
        else { throw MirrorError.restricted }
      #endif
      switch try await container.accountStatus() {
      case .available:
        let user = try await container.userRecordID()
        return SHA256.hash(data: Data(user.recordName.utf8)).map { String(format: "%02x", $0) }
          .joined()
      case .noAccount: throw MirrorError.signedOut
      case .restricted: throw MirrorError.restricted
      default: throw MirrorError.unavailable
      }
    #endif
  }

  func fetch() async throws -> Data? {
    record = nil
    fetchedSource = nil
    missingZone = false
    do {
      let id = CKRecord.ID(recordName: "current", zoneID: zone.zoneID)
      let result = try await db.record(for: id)
      guard result.recordType == "QuotaSnapshot" else { throw MirrorError.invalid }
      record = result
      guard let data = result["payload"] as? Data else { throw MirrorError.invalid }
      if data.isEmpty { return nil }
      fetchedSource = try Mirror.decode(data, now: .now).sourceID
      return data
    } catch let e as CKError where [.zoneNotFound, .userDeletedZone, .unknownItem].contains(e.code)
    {
      missingZone = e.code != .unknownItem
      return nil
    }
  }
  func subscribe() async throws {
    #if os(iOS)
      let id = "QuotaBuoyMirror-v1"
      do {
        _ = try await db.subscription(for: id)
        return
      } catch let error as CKError where error.code == .unknownItem {}
      let subscription = CKDatabaseSubscription(subscriptionID: id)
      let info = CKSubscription.NotificationInfo()
      info.shouldSendContentAvailable = true
      subscription.notificationInfo = info
      _ = try await db.save(subscription)
    #endif
  }
  func replace(_ data: Data?) async throws {
    #if os(macOS)
      if missingZone { _ = try await db.save(zone) }
      try Task.checkCancellation()
      let current =
        record
        ?? CKRecord(
          recordType: "QuotaSnapshot",
          recordID: CKRecord.ID(recordName: "current", zoneID: zone.zoneID))
      // A zero-byte tombstone preserves the change-tag fence. Delete-by-ID cannot do that.
      current["payload"] = (data ?? Data()) as NSData
      let result = try await db.modifyRecords(
        saving: [current], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: true)
      guard let saved = result.saveResults[current.recordID] else { throw MirrorError.invalid }
      record = try saved.get()
    #else
      throw MirrorError.restricted
    #endif
  }
}
