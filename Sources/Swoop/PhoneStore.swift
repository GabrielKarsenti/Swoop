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

/// The secrets this Mac shares with other devices, in the login keychain.
struct LinkStore<Item: Codable> {
  let service: String
  let account: String
  private var query: [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
  }
  func load() -> [Item] {
    var ask = query
    ask[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return [] }
    return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
  }
  @discardableResult
  func save(_ items: [Item]) -> Bool {
    guard !items.isEmpty else {
      SecItemDelete(query as CFDictionary)
      return true
    }
    guard let data = try? JSONEncoder().encode(items) else { return false }
    let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
    guard status == errSecItemNotFound else { return status == errSecSuccess }
    var item = query
    item[kSecValueData] = data
    item[kSecAttrLabel] = service
    return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
  }
}
/// The iPhones and iPads that may use this Mac.
typealias PhoneStore = LinkStore<PairedDevice>
extension LinkStore where Item == PairedDevice {
  init(account: String) { self.init(service: "Swoop iPhone", account: account) }
}
/// The other computers this Mac may use.
typealias ComputerStore = LinkStore<Pairing>
extension LinkStore where Item == Pairing {
  init(account: String) { self.init(service: "Swoop computers", account: account) }
}
