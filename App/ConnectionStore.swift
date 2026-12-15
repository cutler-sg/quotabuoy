import Foundation
import Security

extension Connection {
  private static let preference = "cliProxyEndpoint"
  private static var trustedHost: String? {
    Bundle.main.object(forInfoDictionaryKey: "TrustedProxy") as? String
  }
  static var builtIn: Connection? { active(saved: nil, trustedHost: trustedHost) }
  static var current: Connection? {
    active(saved: UserDefaults.standard.string(forKey: preference), trustedHost: trustedHost)
  }

  // Preserve the original IDs when rotating the key on the built-in endpoint.
  var scope: String? { endpoint == Self.builtIn?.endpoint ? nil : endpoint.identifier }

  func activate() {
    switch self {
    case .custom: UserDefaults.standard.set(endpoint.address, forKey: Self.preference)
    case .bundled: UserDefaults.standard.removeObject(forKey: Self.preference)
    }
  }

  private var query: [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "sg.cutler.QuotaBuoy.management",
      kSecAttrAccount: endpoint.identifier,
    ]
  }

  func store(_ token: String) throws {
    guard case .custom = self else { throw Failure.invalid }
    try Self.save(token, query: query, label: "QuotaBuoy · CLIProxyAPI")
  }

  private static var elevenQuery: [CFString: Any] {
    [
      kSecClass: kSecClassGenericPassword, kSecAttrService: "sg.cutler.QuotaBuoy.elevenlabs",
      kSecAttrAccount: "api.elevenlabs.io",
    ]
  }
  static func elevenKey() throws -> String { try read(elevenQuery) }
  static func saveElevenKey(_ key: String) throws {
    try save(key, query: elevenQuery, label: "QuotaBuoy · ElevenLabs")
  }

  private static func save(_ token: String, query: [CFString: Any], label: String) throws {
    let values: [CFString: Any] = [kSecValueData: Data(token.utf8)]
    var item = query
    item[kSecAttrLabel] = label
    item[kSecValueData] = values[kSecValueData]
    let status = SecItemAdd(item as CFDictionary, nil)
    if status == errSecDuplicateItem {
      guard SecItemUpdate(query as CFDictionary, values as CFDictionary) == errSecSuccess else {
        throw Failure(message: "Keychain could not update the key.")
      }
    } else if status != errSecSuccess {
      throw Failure(message: "Keychain could not save the key.")
    }
  }

  func key() throws -> String {
    switch self {
    case .bundled:
      guard self == Self.builtIn else { throw Failure.invalid }
      return try Self.read(service: "cliproxyapi-management")
    case .custom: return try Self.read(query)
    }
  }

  static func read(service: String) throws -> String {
    try read([kSecClass: kSecClassGenericPassword, kSecAttrService: service])
  }
  private static func read(_ query: [CFString: Any]) throws -> String {
    var request = query
    request[kSecMatchLimit] = kSecMatchLimitOne
    request[kSecReturnData] = true
    var result: CFTypeRef?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
      let bytes = result as? Data,
      let value = String(data: bytes, encoding: .utf8)
    else {
      throw Failure(message: "Keychain access failed. Check the saved key or enter a new one.")
    }
    return try validate(value)
  }
}
