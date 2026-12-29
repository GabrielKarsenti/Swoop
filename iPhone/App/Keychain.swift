import Foundation
import LocalAuthentication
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

/// The password of the person's Mac, if they let this device remember it. Only their face or finger
/// opens it, it never leaves this device, and it is gone when somebody adds another face or finger.
enum MacPassword {
  private static var query: [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "Swoop Mac password", kSecAttrAccount: "unlock"]
  }
  /// What keeps it safe on this device, such as “Face ID”. Nil when nothing does.
  static var guardian: String? {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
    return switch context.biometryType {
    case .faceID: "Face ID"
    case .touchID: "Touch ID"
    default: nil
    }
  }
  static var isThere: Bool {
    let context = LAContext()
    context.interactionNotAllowed = true
    var ask = query
    ask[kSecUseAuthenticationContext] = context
    let status = SecItemCopyMatching(ask as CFDictionary, nil)
    return status == errSecSuccess || status == errSecInteractionNotAllowed
  }
  static func load(for mac: String) async -> String? {
    let context = LAContext()
    context.localizedReason = String(localized: "Unlock \(mac)")
    // Asked for here as well as by the keychain, which then doesn't ask a second time.
    guard (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: context.localizedReason)) == true else { return nil }
    return await Task.detached {
      var ask = query
      (ask[kSecReturnData], ask[kSecUseAuthenticationContext]) = (true, context)
      var found: CFTypeRef?
      guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
      return String(decoding: data, as: UTF8.self)
    }.value
  }
  static func save(_ text: String?) {
    SecItemDelete(query as CFDictionary)
    guard let text, let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, nil) else { return }
    var item = query
    (item[kSecValueData], item[kSecAttrAccessControl]) = (Data(text.utf8), access)
    SecItemAdd(item as CFDictionary, nil)
  }
}
