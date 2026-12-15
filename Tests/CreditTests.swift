import Foundation
import Testing

@testable import QuotaCore

@Test func strictRouterOriginsAndDisabledKeys() throws {
  let config = data(
    """
    [{"base-url":"https://openrouter.ai/api/v1/","keys":[{"auth_index":"a"},{"auth_index":"a"},{"auth_index":"b","disabled":true},{"auth_index":"c","base-url":"https://other.invalid"}]},
    {"base-url":"https://openrouter.ai.evil.invalid/api/v1","keys":[{"auth_index":"d"}]},
    {"base-url":"https://openrouter.ai/api/v1","disabled":true,"keys":[{"auth_index":"e"}]}]
    """)
  #expect(try RouterDiscovery.indices(config) == ["a"])
}

@Test func separateWalletAndKey() throws {
  let key: Decode.Object = ["data": ["usage": 12.0, "usage_daily": 0.0, "limit_remaining": 3.0]]
  let report = try CreditReport.router(
    account: ["data": ["total_credits": 100, "total_usage": 85]], key: key)
  #expect(report.remaining == 15 && report.fraction == nil)
  #expect(report.keyRemaining == 3 && report.keySpend["usage_daily"] == 0)
  let partial = try CreditReport.router(account: nil, key: key)
  #expect(partial.remaining == nil && partial.issue != nil)
  #expect(throws: Failure.self) { try CreditReport.router(account: nil, key: nil) }
}

@Test func allowanceAndOverage() throws {
  let sub = try CreditReport.eleven(
    data(
      #"{"character_limit":100,"character_count":130,"current_overage":{"currency":"usd","amount":"0.25"},"next_character_count_reset_unix":1700000000}"#
    ))
  #expect(sub.remaining == 0 && sub.used == 130 && sub.fraction == 1)
  #expect(sub.renewal == now && sub.overage != nil)
  #expect(throws: Failure.self) {
    try CreditReport.eleven(data(#"{"character_limit":false,"character_count":1}"#))
  }
  let usage = try CreditReport.productUsage(
    data(#"{"columns":["product_type","credits"],"rows":[["tts",20],["tts",30],["music",4]]}"#))
  #expect(usage == ["tts": 50, "music": 4])
}

@Test func replenishmentStopsCreditEstimate() {
  var account = CreditAccount(id: "test", provider: .router)
  for hour in 0...24 {
    account.record(
      CreditReport(provider: .router, remaining: 48 - Double(hour)),
      at: now.addingTimeInterval(Double(hour - 24) * 3600))
  }
  #expect(account.estimate(at: now) == now.addingTimeInterval(86400))
  account.record(CreditReport(provider: .router, remaining: 70), at: now)
  #expect(account.estimate(at: now) == nil)
}
