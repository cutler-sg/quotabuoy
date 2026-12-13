import Foundation
import UserNotifications

enum Alerts {
  static func sync(_ snapshot: Snapshot, options: DisplayOptions) async {
    let center = UNUserNotificationCenter.current()
    let now = Date()
    let pending = await center.pendingNotificationRequests()
    guard !Task.isCancelled else { return }
    let scheduled = Set(pending.map(\.identifier))
    var obsolete = scheduled
    var sent = UserDefaults.standard.dictionary(forKey: "expiryAlerts") as? [String: Double] ?? [:]
    sent = sent.filter { $0.value > now.timeIntervalSince1970 }
    if !options.reminders {
      center.removePendingNotificationRequests(withIdentifiers: Array(scheduled))
      for id in scheduled { sent.removeValue(forKey: id) }
      UserDefaults.standard.set(sent, forKey: "expiryAlerts")
      return
    }
    for account in snapshot.accounts {
      guard account.issue == nil, let grants = account.usage?.grants else {
        obsolete = obsolete.filter { !$0.hasPrefix(account.id + "-") }
        continue
      }
      let valid = grants.compactMap(\.expires).filter { $0 > now }
      for expiry in Set(valid) {
        let id = account.id + "-" + String(expiry.timeIntervalSince1970)
        obsolete.remove(id)
        let delay = expiry.timeIntervalSince(now) - options.lead
        if let current = pending.first(where: { $0.identifier == id }) {
          if let fire = (current.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate(),
            abs(fire.timeIntervalSince(now) - max(1, delay)) < 5
          {
            continue
          }
        } else if sent[id] != nil {
          continue
        }
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else {
          continue
        }
        guard !Task.isCancelled else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(account.title) · reset expiry"
        content.body =
          "Manual resets expire \(expiry.formatted(date:.abbreviated,time:.shortened)). Check availability in QuotaBuoy."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
        do {
          try await center.add(
            UNNotificationRequest(identifier: id, content: content, trigger: trigger))
          sent[id] = expiry.timeIntervalSince1970
        } catch { continue }
      }
    }
    guard !Task.isCancelled else { return }
    center.removePendingNotificationRequests(withIdentifiers: Array(obsolete))
    for key in obsolete { sent.removeValue(forKey: key) }
    UserDefaults.standard.set(sent, forKey: "expiryAlerts")
  }
}
