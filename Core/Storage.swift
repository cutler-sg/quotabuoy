import Foundation

enum Storage {
  static var file: URL {
    #if SHARED_QUOTAS
      if let group = Bundle.main.object(forInfoDictionaryKey: "QuotaGroup") as? String,
        !group.hasPrefix("."),
        let directory = FileManager.default.containerURL(
          forSecurityApplicationGroupIdentifier: group)
      {
        return directory.appending(path: "QuotaBuoy/snapshot.json")
      }
    #endif
    return URL.applicationSupportDirectory.appending(path: "QuotaBuoy/snapshot.json")
  }
  static func read() -> Snapshot {
    guard let data = try? Data(contentsOf: file),
      let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data),
      Set(snapshot.accounts.map(\.id)).count == snapshot.accounts.count
    else { return Snapshot() }
    return snapshot.valid(at: .now)
  }
  static func write(_ snapshot: Snapshot) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
  }
}

extension Storage {
  private static var preferences: UserDefaults {
    #if SHARED_QUOTAS
      if let group = Bundle.main.object(forInfoDictionaryKey: "QuotaGroup") as? String,
        !group.hasPrefix("."), let suite = UserDefaults(suiteName: group)
      {
        return suite
      }
    #endif
    return .standard
  }

  static var options: DisplayOptions {
    get {
      if let data = preferences.data(forKey: "quotaDisplay"),
        let value = try? JSONDecoder().decode(DisplayOptions.self, from: data)
      {
        return value
      }
      return DisplayOptions(remaining: UserDefaults.standard.bool(forKey: "showRemaining"))
    }
    set {
      if let data = try? JSONEncoder().encode(newValue) {
        preferences.set(data, forKey: "quotaDisplay")
      }
    }
  }
}
