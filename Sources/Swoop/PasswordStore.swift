import AppKit
import Policy
import Security

/// The passwords the person saved in Settings, in the login keychain and nowhere else. The list has
/// their names and places. A password itself is only read at the moment it is typed.
struct PasswordStore: Sendable {
  let service: String
  #if LAB
    static let own = PasswordStore(service: "Swoop lab password")
  #else
    static let own = PasswordStore(service: SavedPassword.service)
  #endif
  /// The place is kept next to the password too. macOS lets other apps change what an item says about
  /// itself, but not this part.
  private struct Secret: Codable {
    let password: String
    let place: SavedPassword.Place
  }
  private func query(_ id: UUID) -> [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString]
  }

  func list() -> [SavedPassword] {
    let ask: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true,
    ]
    var found: CFTypeRef?
    guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess, let items = found as? [[CFString: Any]] else { return [] }
    return items.compactMap { item in
      guard let data = item[kSecAttrGeneric] as? Data, let saved = try? JSONDecoder().decode(SavedPassword.self, from: data),
        saved.id.uuidString == item[kSecAttrAccount] as? String
      else { return nil }
      return saved
    }
    .sorted { ($0.name.lowercased(), $0.place.title, $0.id.uuidString) < ($1.name.lowercased(), $1.place.title, $1.id.uuidString) }
  }
  /// Adds it, or replaces the one with the same id.
  func save(_ saved: SavedPassword, _ password: String) throws {
    let about = try JSONEncoder().encode(saved), secret = try JSONEncoder().encode(Secret(password: password, place: saved.place))
    let content: [CFString: Any] = [kSecValueData: secret, kSecAttrGeneric: about, kSecAttrLabel: "Swoop: " + saved.name]
    var status = SecItemUpdate(query(saved.id) as CFDictionary, content as CFDictionary)
    if status == errSecItemNotFound {
      status = SecItemAdd(query(saved.id).merging(content) { $1 } as CFDictionary, nil)
    }
    guard status == errSecSuccess else { throw Problem("The Keychain didn’t save it" + Self.why(status)) }
  }
  func password(of saved: SavedPassword) throws -> String {
    var ask = query(saved.id)
    ask[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(ask as CFDictionary, &found)
    guard status == errSecSuccess, let data = found as? Data else { throw Problem("The Keychain didn’t give Swoop that password" + Self.why(status)) }
    guard let secret = try? JSONDecoder().decode(Secret.self, from: data), secret.place == saved.place else {
      throw Problem("Where that password belongs was changed outside Swoop, so I didn’t type it. Replace it in Swoop’s Settings.")
    }
    return secret.password
  }
  func delete(_ id: UUID) throws {
    let status = SecItemDelete(query(id) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else { throw Problem("The Keychain didn’t delete it" + Self.why(status)) }
  }
  /// What an app has to be to get its password, from the app the person picked.
  static func place(of app: URL) throws -> SavedPassword.Place {
    guard let bundle = Bundle(url: app), let id = bundle.bundleIdentifier else { throw Problem("That isn’t an app Swoop can type in.") }
    let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    guard !SavedPassword.isBrowser(id) else { throw Problem(name + " is a browser. Choose “A website” and enter the address of the sign-in page.") }
    guard let signature = Signature.of(app) else { throw Problem(name + " isn’t signed, so Swoop couldn’t tell it from a fake one.") }
    return .app(bundle: id, name: name, signature: signature)
  }
  private static func why(_ status: OSStatus) -> String {
    (SecCopyErrorMessageString(status, nil) as String?).map { ": " + $0 } ?? "."
  }
}

/// Who macOS says an app is. A name and an identifier can be copied, a signature can't.
enum Signature {
  /// What an app has to meet to be this one, also after an update.
  static func of(_ app: URL) -> String? {
    var code: SecStaticCode?
    var rule: SecRequirement?
    var text: CFString?
    guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
      SecCodeCopyDesignatedRequirement(code, [], &rule) == errSecSuccess, let rule,
      SecRequirementCopyString(rule, [], &text) == errSecSuccess
    else { return nil }
    return text as String?
  }
  enum Match { case same, other
    /// The app was updated while it was open. macOS can't vouch for the copy that is still running.
    case updated
  }
  /// Whether the app that is running now meets it.
  static func fits(_ pid: pid_t, _ signature: String) -> Match {
    var code: SecCode?
    var rule: SecRequirement?
    guard SecRequirementCreateWithString(signature as CFString, [], &rule) == errSecSuccess, let rule,
      SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid: pid] as CFDictionary, [], &code) == errSecSuccess, let code
    else { return .other }
    switch SecCodeCheckValidity(code, [], rule) {
    case errSecSuccess: return .same
    case errSecCSStaticCodeChanged: return .updated
    default: return .other
    }
  }
  /// A browser from its real maker. Swoop believes what it says about the address of a page.
  static func browser(_ target: Target) -> Match {
    #if LAB
      if let id = NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier, id.hasPrefix("local.swoop.fixture.") { return .same }
    #endif
    guard SavedPassword.isBrowser(target.bundle) else { return .other }
    return fits(target.pid, "anchor apple generic and identifier \"" + target.bundle + "\"")
  }
}
