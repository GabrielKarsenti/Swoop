import AppKit
import Foundation
import Policy
import Security

/// An iPhone or iPad that may use this Mac.
struct PairedDevice: Codable, Equatable, Identifiable {
  var device: Device
  var pairing: Pairing
  var id: String { pairing.name }
}

/// The secrets this Mac shares with its iPhone and iPad, in the login keychain.
struct PhoneStore {
  let account: String
  private var query: [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "Swoop iPhone", kSecAttrAccount: account]
  }
  func load() -> [PairedDevice] {
    var ask = query
    ask[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return [] }
    return (try? JSONDecoder().decode([PairedDevice].self, from: data)) ?? []
  }
  @discardableResult
  func save(_ devices: [PairedDevice]) -> Bool {
    guard !devices.isEmpty else {
      SecItemDelete(query as CFDictionary)
      return true
    }
    guard let data = try? JSONEncoder().encode(devices) else { return false }
    let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
    guard status == errSecItemNotFound else { return status == errSecSuccess }
    var item = query
    item[kSecValueData] = data
    item[kSecAttrLabel] = "Swoop iPhone"
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }
}
