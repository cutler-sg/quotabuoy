import Foundation

extension Snapshot {
  static func example(at now: Date) -> Snapshot {
    Snapshot(
      accounts: [
        Account(
          id: "a48d", provider: "claude",
          usage: Usage(
            windows: [
              WindowLimit(label: "5 hours", used: 18, reset: now.addingTimeInterval(7260)),
              WindowLimit(label: "Weekly", used: 42, reset: now.addingTimeInterval(451000)),
              WindowLimit(
                label: "Weekly · Fable", used: 92, reset: now.addingTimeInterval(451000),
                scoped: true),
            ], plan: "Max",
            grants: [Grant(count: 2, expires: now.addingTimeInterval(36000), label: "Fable reset")]),
          fetched: now),
        Account(
          id: "e1c9", provider: "claude",
          usage: Usage(
            windows: [
              WindowLimit(label: "Weekly", used: 4, reset: now.addingTimeInterval(330000))
            ], plan: "Pro"), fetched: now.addingTimeInterval(-1020), issue: "Rate limited"),
        Account(
          id: "f152", provider: "codex",
          usage: Usage(
            windows: [
              WindowLimit(label: "5 hours", used: 13, reset: now.addingTimeInterval(2400)),
              WindowLimit(label: "Weekly", used: 78, reset: now.addingTimeInterval(122000)),
              WindowLimit(
                label: "Spark · Daily", used: 0, reset: now.addingTimeInterval(16200), scoped: true),
            ], plan: "Pro", notes: ["1 reset banked"]), fetched: now),
        Account(
          id: "b927", provider: "openrouter-direct", usage: Usage(balance: 11.48), fetched: now),
      ], checked: now)
  }
}

extension Snapshot {
  static func dashboardExample(at now: Date) -> Snapshot {
    let weekly = now.addingTimeInterval(450000)
    let grants = [6, 12].map { months in
      Grant(
        count: 1, expires: now.addingTimeInterval(86 * 86400),
        label: "Fable reset after \(months) months")
    }
    return Snapshot(
      accounts: [
        Account(
          id: "a", provider: "antigravity",
          usage: Usage(
            windows: [
              WindowLimit(
                label: "Gemini Models · Weekly Limit Remaining", used: 1.4, reset: weekly),
              WindowLimit(
                label: "Gemini Models · Five Hour Limit Remaining", used: 0,
                reset: now.addingTimeInterval(14400)),
              WindowLimit(label: "Claude and GPT models · Weekly Limit Remaining", used: 0),
              WindowLimit(label: "Claude and GPT models · Five Hour Limit Remaining", used: 0),
            ], plan: "Google AI Pro"), fetched: now),
        Account(
          id: "b", provider: "claude",
          usage: Usage(
            windows: [
              WindowLimit(label: "Weekly", used: 4, reset: weekly),
              WindowLimit(label: "Weekly · Fable", used: 2, reset: weekly, scoped: true),
            ], plan: "Max 20×", notes: ["Extra spend SGD 0.00 of SGD 30.00"], grants: grants),
          fetched: now),
        Account(
          id: "c", provider: "codex",
          usage: Usage(
            windows: [
              WindowLimit(label: "Weekly", used: 13, reset: now.addingTimeInterval(580000))
            ], plan: "Pro", notes: ["61,159.13 credits"],
            grants: [Grant(count: 1, expires: now.addingTimeInterval(43000))]), fetched: now),
        Account(
          id: "d", provider: "xai",
          usage: Usage(
            windows: [
              WindowLimit(label: "Weekly", used: 36, reset: now.addingTimeInterval(130000))
            ], plan: "SuperGrok",
            notes: ["Pay as you go disabled", "GrokBot · 36% of shared quota"]), fetched: now),
      ], checked: now)
  }
}
