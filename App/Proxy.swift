import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

actor Proxy: Source {
  private static let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForRequest = 10
    config.timeoutIntervalForResource = 20
    return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
  }()
  private var management: (url: URL, key: String, v8: Bool)?
  private var throttle: Failure?
  private let router = Credential(provider: "openrouter-direct", index: "local", direct: true)

  private let connection: Connection
  private var verified: [Credential]?

  init(connection: Connection) { self.connection = connection }

  func verifyAndSave(key: String?) async throws {
    let token = try key ?? connection.key()
    let accounts = try await list(token)
    if let key { try connection.store(key) }
    verified = accounts
  }

  private func send(_ url: URL, key: String, body: Data? = nil, management: Bool = true)
    async throws -> Data
  {
    if management, let throttle { throw throttle }
    var request = URLRequest(url: url)
    request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    if let body {
      request.httpMethod = "POST"
      request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    let (data, response) = try await Self.session.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw Failure.invalid }
    guard (200...299).contains(http.statusCode) else {
      let error = Failure.status(
        http.statusCode, management: management,
        after: http.value(forHTTPHeaderField: "Retry-After"), now: .now)
      if management && error.retry != nil { throttle = error }
      throw error
    }
    return data
  }

  func discover() async throws -> [Credential] {
    if let verified { return verified }
    return try await list(connection.key())
  }

  private func list(_ token: String) async throws -> [Credential] {
    let base = connection.endpoint.url
    var items: [Credential]
    let modern = base.appending(path: "v8/management")
    do {
      let data = try await send(modern.appending(path: "credentials"), key: token)
      items = try Decode.credentials(data)
      management = (modern, token, true)
    } catch let error as Failure where ["Proxy HTTP 404", "Proxy HTTP 405"].contains(error.message)
    {
      let legacy = base.appending(path: "v0/management")
      items = try Decode.credentials(await send(legacy.appending(path: "auth-files"), key: token))
      management = (legacy, token, false)
    }
    let scope = connection.scope
    for index in items.indices { items[index].endpointID = scope }
    if Bundle.main.object(forInfoDictionaryKey: "RouterEnabled") as? String == "YES" {
      items.append(router)
    }
    return items
  }

  func fetch(_ item: Credential) async throws -> Usage {
    if item.direct {
      return try Decode.router(
        await send(
          URL(string: "https://openrouter.ai/api/v1/credits")!,
          key: Connection.read(service: "quotabuoy-openrouter"),
          management: false))
    }
    guard let management else { throw Failure.invalid }
    var headers = ["Authorization": "Bearer $TOKEN$", "Content-Type": "application/json"]
    func read(_ headers: [String: String], _ url: String, _ data: String? = nil) async throws
      -> Decode.Object
    {
      var request: Decode.Object = [
        management.v8 ? "authIndex" : "auth_index": item.index,
        "method": data == nil ? "GET" : "POST", "url": url, "header": headers,
      ]
      request["data"] = data
      let path = management.v8 ? "requests/api-call" : "api-call"
      let response = try await send(
        management.url.appending(path: path), key: management.key,
        body: JSONSerialization.data(withJSONObject: request))
      return try Decode.payload(response)
    }
    var result = Usage()
    switch item.provider {
    case "claude", "codex":
      let claude = item.provider == "claude"
      if claude {
        headers["anthropic-beta"] = "oauth-2025-04-20"
        headers["User-Agent"] = "claude-cli/2.1.280 (external, cli)"
      } else {
        headers["User-Agent"] =
          "codex-tui/0.149.1 (Mac OS 26.5.2; arm64) iTerm.app/3.6.11 (codex-tui; 0.149.1)"
      }
      let base =
        claude ? "https://api.anthropic.com/api/oauth/" : "https://chatgpt.com/backend-api/wham/"
      let body = try await read(headers, base + "usage")
      result = try Decode.usage(body, provider: item.provider, now: .now)
      do {
        let details = try await read(
          headers,
          base + (claude ? "usage?cedar_ember=1&skip_spend=1" : "rate-limit-reset-credits"))
        result.grants = try Decode.grants(details, claude: claude)
      } catch {
        result.grantIssue = "Reset details unavailable"
        result.retry = (error as? Failure)?.retry
      }
      if claude, result.retry == nil, let profile = try? await read(headers, base + "profile"),
        let org = profile["organization"] as? Decode.Object,
        let tier = org["rate_limit_tier"] as? String
      {
        if tier.hasSuffix("claude_max_20x") {
          result.plan = "Max 20×"
        } else if tier.hasSuffix("claude_max_5x") {
          result.plan = "Max 5×"
        } else if tier.hasSuffix("claude_pro") {
          result.plan = "Pro"
        }
      }
    case "antigravity":
      headers["User-Agent"] = "antigravity/hub/2.23.0 darwin/arm64"
      let assist = try? await read(
        headers,
        "https://daily-cloudcode-pa.googleapis.com/v1internal:loadCodeAssist",
        #"{"metadata":{"ideType":"ANTIGRAVITY"}}"#)
      let tier = (assist?["paidTier"] ?? assist?["currentTier"]) as? Decode.Object
      result.plan = tier?["name"] as? String ?? tier?["id"] as? String
      guard
        let project = item.project ?? assist?["cloudaicompanionProject"] as? String
          ?? (assist?["cloudaicompanionProject"] as? Decode.Object)?["id"] as? String
      else { throw Failure(message: "Missing Antigravity project") }
      let data = String(decoding: try JSONEncoder().encode(["project": project]), as: UTF8.self)
      for host in [
        "daily-cloudcode-pa.googleapis.com", "daily-cloudcode-pa.sandbox.googleapis.com",
        "cloudcode-pa.googleapis.com",
      ] {
        do {
          let response = try await read(
            headers,
            "https://" + host + "/v1internal:retrieveUserQuotaSummary", data)
          result.merge(Decode.grouped(response))
          if result.windows.contains(where: { $0.label.localizedCaseInsensitiveContains("gemini") })
          {
            break
          }
        } catch {
          if (error as? Failure)?.retry != nil || host == "cloudcode-pa.googleapis.com" {
            if result.windows.isEmpty { throw error }
            result.notes.append("Partial model coverage")
            result.retry = (error as? Failure)?.retry
            break
          }
        }
      }
    case "xai":
      let base = "https://cli-chat-proxy.grok.com/v1/"
      headers["x-xai-token-auth"] = "xai-grok-cli"
      headers["x-grok-client-version"] = "1.0.70"
      headers["User-Agent"] = "grok-pager/1.0.70 grok-shell/1.0.70 (macos; aarch64)"
      headers["x-userid"] = item.userID
      for path in ["billing?format=credits", "billing"] {
        do { result.merge(Decode.xai(try await read(headers, base + path))) } catch {
          if (error as? Failure)?.retry != nil || path == "billing" && result.windows.isEmpty {
            throw error
          }
          result.notes.append("Partial billing data")
        }
      }
      if let settings = try? await read(headers, base + "settings") {
        result.plan =
          (settings["subscription_tier_display"] ?? settings["subscriptionTierDisplay"]) as? String
      }
    case "kimi":
      let host = item.international ? "api.kimi.ai" : "api.kimi.com"
      result = Decode.kimi(try await read(headers, "https://" + host + "/coding/v1/usages"), .now)
    case "devin":
      headers = ["Content-Type": "application/json", "Connect-Protocol-Version": "1"]
      result = Decode.devin(
        try await read(
          headers,
          "https://server.codeium.com/exa.seat_management_pb.SeatManagementService/GetUserStatus",
          #"{"metadata":{"ideName":"chisel","ideVersion":"3000.10.21","apiKey":"$TOKEN$","locale":"en","os":"darwin","extensionVersion":"3000.10.21","clientName":"chisel"}}"#
        ))
    default:
      guard management.v8, let plugin = item.plugin else {
        throw Failure(message: "No supported proxy quota route")
      }
      let url = management.url.appending(path: "plugins/\(plugin)/quota")
      let response = try await send(
        url, key: management.key, body: JSONEncoder().encode(["auth_index": item.index]))
      result = Decode.grouped(try Decode.object(response))
    }
    guard
      !result.windows.isEmpty || !result.notes.isEmpty || result.resetSummary != nil
        || result.grants?.isEmpty == false
    else {
      throw Failure(message: "No quota reported")
    }
    return result
  }
  var retry: Date? { throttle?.retry }
}
