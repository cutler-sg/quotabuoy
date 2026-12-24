import CryptoKit
import Foundation

extension Snapshot {
  func projected(
    source: String, key: SymmetricKey, options: DisplayOptions, hidden: String, now: Date
  ) -> Mirror {
    func digest(_ parts: String...) -> String {
      let input = ([connectionID ?? ""] + parts).map { "\($0.utf8.count):" + $0 }.joined()
      return HMAC<SHA256>.authenticationCode(for: Data(input.utf8), using: key).map {
        String(format: "%02x", $0)
      }.joined()
    }
    func id(_ target: QuotaTarget) -> String { digest("window", target.account, target.label) }
    let dials = providers(options: options)
    let visible = menuDials(hidden: hidden, options: options)
    func primary(_ dial: ProviderDial) -> String? {
      (dial.pins?.primary ?? dial.primary?.target).map(id)
    }
    let rows = accounts.map { account in
      let usage = account.valid(at: now).usage
      // One value outside the shared format would reject every account, so bound it here.
      var seen = Set<String>()
      let windows = (usage?.windows ?? []).compactMap { limit -> Mirror.Limit? in
        let key = id(Reading(account: account, limit: limit).target)
        guard limit.used.isFinite, seen.insert(key).inserted else { return nil }
        let name = limit.displayName
        let fallback =
          [604800: "Weekly", 18000: "5 hours", 86400: "Daily"][Int(limit.duration ?? 0)] ?? "Quota"
        return Mirror.Limit(
          id: key,
          label: Mirror.labels.contains(name) ? name : fallback,
          periodSeconds: limit.duration.map(Int.init), used: min(100, max(0, limit.used)),
          resetAt: limit.reset)
      }
      let grants = (usage?.activeGrants(at: now) ?? []).filter { $0.count > 0 }.map {
        Mirror.Reset(count: $0.count, expiresAt: $0.expires, paused: $0.paused)
      }
      return Mirror.Row(
        id: digest("account", account.id),
        provider: Mirror.providers.contains(account.provider) ? account.provider : "other",
        fetchedAt: account.fetched,
        status: usage == nil ? .unavailable : (account.issue == nil ? .ok : .cached),
        windows: windows, grants: grants, alias: options[alias: account, connection: connectionID])
    }
    return Mirror(
      sourceID: source, revision: 1, publishedAt: now,
      intervalSeconds: Int(min(86400, options.interval)),
      display: options.remaining ? .remaining : .used, primary: visible.compactMap(primary),
      overview: dials.flatMap { [primary($0), $0.pins?.secondary.map(id)].compactMap { $0 } },
      accounts: rows)
  }
}
