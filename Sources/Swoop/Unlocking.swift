import AppKit
import Policy

/// Types the person's password on the Mac's own lock screen, for the iPhone or iPad they paired. The
/// password comes from there each time. It is never kept, never written down and never asked for by
/// Swoop, Claude or ChatGPT.
@MainActor
enum LockScreen {
  /// Only macOS's own login window counts, and only while it is what somebody at the Mac would see.
  /// Keys go to that one process, so they can't end up in a chat or a web page.
  private static var door: pid_t? {
    #if LAB
      if let double = Lab.lock { return double.isLocked ? getpid() : nil }
    #endif
    guard Machine.isLocked, isMine, let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == "com.apple.loginwindow" else { return nil }
    var path = [CChar](repeating: 0, count: 4096)
    guard proc_pidpath(front.processIdentifier, &path, UInt32(path.count)) > 0,
      String(cString: path) == "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
    else { return nil }
    return front.processIdentifier
  }
  /// The lock screen in front is for this account and not for somebody else's.
  private static var isMine: Bool {
    let now = CGSessionCopyCurrentDictionary() as? [String: Any]
    return now?["kCGSSessionOnConsoleKey"] as? Bool == true && now?["kCGSessionLoginDoneKey"] as? Bool == true && (now?["kCGSSessionUserIDKey"] as? NSNumber)?.uint32Value == getuid()
  }
  static func isReady() async -> Bool {
    // Until somebody seems to be there, macOS doesn't take a password at all.
    Machine.wake()
    for _ in 0..<25 {
      if door != nil { return true }
      try? await Task.sleep(for: .milliseconds(200))
    }
    return false
  }
  /// True once the Mac is unlocked, false when it didn't take the password.
  static func open(with password: String) async throws -> Bool {
    guard await isReady(), let pid = door else { throw Problem("Your Mac isn’t showing its lock screen, so nothing was typed. Try again.") }
    // It comes up a moment before it takes keys.
    try await Task.sleep(for: .milliseconds(500))
    let source = CGEventSource(stateID: .hidSystemState)
    func press(_ key: CGKeyCode, _ text: [UniChar] = []) throws {
      guard door == pid else { throw Problem("Your Mac’s lock screen went away, so Swoop stopped typing.") }
      for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) else { throw Problem("macOS didn’t let Swoop type.") }
        event.flags = []
        if !text.isEmpty { event.keyboardSetUnicodeString(stringLength: text.count, unicodeString: text) }
        event.postToPid(pid)
      }
    }
    for letter in password {
      try press(49, Array(String(letter).utf16))
      try await Task.sleep(for: .milliseconds(12))
    }
    try press(36)
    for _ in 0..<30 {
      try await Task.sleep(for: .milliseconds(200))
      #if LAB
        if let double = Lab.lock {
          if !double.isLocked { return true }
          continue
        }
      #endif
      if !Machine.isLocked { return true }
    }
    return false
  }
}

extension PhoneLink {
  /// The paired devices may unlock this Mac with its password.
  var unlocks: Bool {
    get { !session.preferences.bool(forKey: "unlockOff") }
    set {
      session.preferences.set(!newValue, forKey: "unlockOff")
      onChange()
    }
  }
  func mayUnlock() throws {
    guard unlocks else { throw Problem("Unlocking from here is off. Turn it on in Swoop’s Settings on your Mac.") }
    guard AXIsProcessTrusted() else { throw Problem("Turn on Accessibility for Swoop on your Mac, in its Settings.") }
    guard !tries.isOver else { throw Problem("That was wrong \(UnlockTries.limit) times, so now your Mac has to be unlocked at the Mac itself.") }
  }
  /// Opens the card for the lock screen.
  func unlockBox(_ card: PasswordCard) async throws -> PasswordBox {
    try mayUnlock()
    guard await LockScreen.isReady() else { throw Problem("Your Mac isn’t showing its lock screen. Try again in a moment.") }
    (card.place, card.unlocks) = ("your Mac", true)
    return PasswordBox(id: card.id, place: card.place, isSafe: true, unlocks: true)
  }
  /// Returns only once the Mac is unlocked.
  func unlock(_ text: String) async throws {
    guard AppDelegate.locked else { return }
    try mayUnlock()
    guard (1...PasswordDraft.limit).contains(text.count), ActionPolicy.clean(text) else { throw Problem("That password has characters Swoop can’t type.") }
    guard try await LockScreen.open(with: text) else {
      tries.missed()
      throw Problem("Your Mac didn’t take that password.")
    }
    tries.opened()
  }
}
