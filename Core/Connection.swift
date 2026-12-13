import CryptoKit
import Foundation

struct Endpoint: Equatable, Sendable {
  let url: URL
  var address: String { url.absoluteString }
  var identifier: String {
    SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  init(_ raw: String) throws {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let invalid = Failure(
      message: "Enter a proxy URL without credentials, query parameters or fragments.")
    guard var parts = URLComponents(string: text, encodingInvalidCharacters: false),
      let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
      parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
      !text.contains("%"), !text.contains("\\"),
      !text.contains(where: { $0.isWhitespace || $0.isNewline }),
      text.split(separator: "/").dropFirst().first?.hasSuffix(":") == false,
      (1...65535).contains(parts.port ?? 443)
    else { throw invalid }
    guard
      scheme == "https" || (scheme == "http" && ["localhost", "127.0.0.1", "[::1]"].contains(host))
    else {
      throw Failure(message: "Use HTTPS, or HTTP on localhost only.")
    }
    parts.scheme = scheme
    parts.host = host
    if parts.port == (scheme == "https" ? 443 : 80) { parts.port = nil }
    var path = parts.path.split(separator: "/").map(String.init)
    guard !path.contains("."), !path.contains("..") else { throw invalid }
    if path.suffix(2) == ["v0", "management"] || path.suffix(2) == ["v8", "management"] {
      path.removeLast(2)
    }
    parts.path = path.isEmpty ? "" : "/" + path.joined(separator: "/")
    guard let url = parts.url else { throw invalid }
    self.url = url
  }
}

enum Connection: Equatable, Sendable {
  case bundled(Endpoint)
  case custom(Endpoint)

  var endpoint: Endpoint {
    switch self {
    case .bundled(let e), .custom(let e): e
    }
  }

  static func active(saved: String?, trustedHost: String?) -> Connection? {
    if let saved { return (try? Endpoint(saved)).map(Connection.custom) }
    guard let trustedHost,
      trustedHost.range(of: #"^[A-Za-z0-9.-]+(:[0-9]{1,5})?$"#, options: .regularExpression) != nil,
      let endpoint = try? Endpoint("https://" + trustedHost)
    else { return nil }
    return .bundled(endpoint)
  }

  static func candidate(current: Connection?, address: String, key: String) throws -> (
    Connection, String?
  ) {
    let destination = try Endpoint(address)
    if key.isEmpty, let current, destination == current.endpoint { return (current, nil) }
    return (.custom(destination), try Self.validate(key))
  }

  static func validate(_ key: String) throws -> String {
    let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
      throw Failure(message: "Enter the management key without a Bearer prefix or spaces.")
    }
    return token
  }
}

extension Endpoint {
  var dashboard: URL? {
    var parts = URLComponents(
      url: url.appending(path: "management.html"), resolvingAgainstBaseURL: false)
    parts?.fragment = "/quota"
    return parts?.url
  }
}
