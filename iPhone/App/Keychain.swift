import Foundation
import Security

/// The secret shared with the Mac. It stays on this iPhone and out of its backups.
enum Keychain {
  private static var query: [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "Swoop Mac", kSecAttrAccount: "paired"]
  }
  static func load() -> Pairing? {
    var ask = query
    ask[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
    return try? JSONDecoder().decode(Pairing.self, from: data)
  }
  @discardableResult
  static func save(_ pairing: Pairing?) -> Bool {
    SecItemDelete(query as CFDictionary)
    guard let pairing else { return true }
    guard let data = try? JSONEncoder().encode(pairing) else { return false }
    var item = query
    item[kSecValueData] = data
    // A call goes on with the phone locked, so it has to be readable then.
    item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }
}
