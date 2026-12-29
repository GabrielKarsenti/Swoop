import Foundation
import Security

/// The secret shared with the Mac. It stays on this iPhone and out of its backups. The widgets are allowed to read it too.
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
    guard let pairing else {
      SecItemDelete(query as CFDictionary)
      return true
    }
    guard let data = try? JSONEncoder().encode(pairing) else { return false }
    SecItemDelete(query as CFDictionary)
    var item = query
    item[kSecValueData] = data
    // A call goes on with the phone locked, so it has to be readable then.
    item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    if let group = Shelf.group {
      var shared = item
      shared[kSecAttrAccessGroup] = group
      if SecItemAdd(shared as CFDictionary, nil) == errSecSuccess { return true }
    }
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }
  /// Before 1.10 only the app itself could read it.
  static func share() {
    guard let group = Shelf.group else { return }
    var ask = query
    ask[kSecAttrAccessGroup] = group
    guard SecItemCopyMatching(ask as CFDictionary, nil) == errSecItemNotFound, let pairing = load() else { return }
    save(pairing)
  }
}
