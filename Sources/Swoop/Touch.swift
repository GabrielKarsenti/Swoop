import AppKit
import Carbon.HIToolbox
import Policy

/// Presses and types on the Mac for the person who is looking at it on their iPhone or iPad.
///
/// It is the person's own finger, so it goes anywhere their mouse and keyboard would, macOS's pop-ups
/// included. What they type isn't kept, shown or learned from.
/// That is also why nothing else may call it: Swoop's own clicks and Claude's stay in `Desktop`, with
/// its rules, and answer such a pop-up only when the user's words ask for it. Only `PhoneLink` gets here, with a packet from a paired
/// device that is looking at this display right now.
@MainActor
extension PhoneLink {
  func press(_ press: Press, _ guest: Guest) {
    guard let display = guest.cast?.display, let point = press.point(on: CGDisplayBounds(display)), mayTouch(guest) else { return }
    let count = press.isSecondary ? 1 : guest.presses.add(point, at: ProcessInfo.processInfo.systemUptime, within: NSEvent.doubleClickInterval + 0.15)
    after(guest) {
      // Like on an iPhone, a tap on a page that still glides only stops it.
      if guest.finger.still() { return }
      await Self.click(point, count: count, secondary: press.isSecondary, Mouse.flags(press.keys))
    }
  }
  /// Scrolls, drags and moves windows while the finger is down.
  func finger(_ finger: Finger, _ guest: Guest) {
    guard let display = guest.cast?.display, presses else { return guest.finger.drop() }
    if finger.phase == .down {
      guard mayTouch(guest) else { return }
      wake()
    }
    inTurn(guest) {
      if await guest.finger.take(finger, on: CGDisplayBounds(display)) { guest.send(.holding) }
    }
  }
  /// What three fingers do on the Mac's own trackpad, through the shortcut macOS has for it.
  func swipe(_ swipe: Swipe, _ guest: Guest) {
    guard let display = guest.cast?.display, mayTouch(guest) else { return }
    after(guest) {
      let isOpen = Overview.isOpen
      #if LAB
        Lab.note("swipe \(swipe.rawValue), overview \(isOpen)")
      #endif
      if !isOpen { guest.showsWindows = false }
      let act: Overview
      switch swipe {
      case .up:
        // It opens Mission Control and never closes it, but it does go back from the windows of one app.
        guard !isOpen || guest.showsWindows else { return }
        act = isOpen ? .app : .windows
      case .down:
        // macOS shows nothing then, and yet ignores the next swipe to the side.
        guard isOpen || !Overview.isFull else {
          return guest.send(.unpressed("This app fills the screen, so its windows can’t be shown side by side. Swipe up for every window."))
        }
        act = .app
      case .left, .right: act = swipe == .left ? .next : .last
      }
      guard let (code, flags) = act.shortcut ?? (isOpen ? Overview.windows.shortcut : nil) else {
        return guest.send(.unpressed("“" + act.title + "” is off on your Mac. Turn it on in System Settings > Keyboard > Keyboard Shortcuts > Mission Control."))
      }
      // The display with the pointer is the one that moves.
      let bounds = CGDisplayBounds(display)
      if let pointer = CGEvent(source: nil)?.location, !bounds.contains(pointer) {
        CGWarpMouseCursorPosition(CGPoint(x: bounds.midX, y: bounds.midY))
      }
      // Nothing moves to the side while the windows of one app are shown.
      if guest.showsWindows, act == .next || act == .last, let (code, flags) = Overview.app.shortcut {
        await Self.strike(code, flags, holding: 50)
        try? await Task.sleep(for: .milliseconds(500))
      }
      guest.showsWindows = act == .app && !isOpen
      // macOS misses these when the key comes up at once.
      await Self.strike(code, flags, holding: 50)
    }
  }
  /// Goes where the Mac's cursor is, like the keyboard in front of it.
  func type(_ typed: Typed, _ guest: Guest) {
    guard guest.cast?.display != nil, let lines = typed.lines, mayTouch(guest) else { return }
    after(guest) {
      for _ in 0..<typed.erased { await Self.strike(CGKeyCode(kVK_Delete)) }
      for (n, line) in lines.enumerated() {
        // A new line in what was pasted. A plain Return would send it in a chat.
        if n > 0 { await Self.strike(CGKeyCode(kVK_Return), .maskShift) }
        await Self.write(line)
      }
    }
  }
  func key(_ name: String, _ guest: Guest) {
    guard guest.cast?.display != nil, let key = Key(name), let code = Desktop.code(key), mayTouch(guest) else { return }
    after(guest) { await Self.strike(code, Desktop.flags(key)) }
  }
  private func mayTouch(_ guest: Guest) -> Bool {
    let why =
      !presses ? "Pressing and typing are off on your Mac. Turn them on in Swoop’s settings there."
      : AppDelegate.locked ? "Your Mac is locked. Unlock it first."
      : !AXIsProcessTrusted() ? "Turn on Accessibility for Swoop on your Mac, in its Settings." : nil
    if let why { guest.send(.unpressed(why)) }
    return why == nil
  }
  private func after(_ guest: Guest, _ act: @escaping @MainActor () async -> Void) {
    wake()
    inTurn(guest, act)
  }
  /// One thing after the other, in the order the fingers did them.
  private func inTurn(_ guest: Guest, _ act: @escaping @MainActor () async -> Void) {
    let before = guest.pressing
    guest.pressing = Task {
      await before?.value
      await act()
    }
  }
  private static func strike(_ code: CGKeyCode, _ flags: CGEventFlags = [], _ letters: [UniChar]? = nil, holding: Int = 0) async {
    let source = CGEventSource(stateID: .hidSystemState)
    for down in [true, false] {
      guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
      event.flags = flags
      if let letters { event.keyboardSetUnicodeString(stringLength: letters.count, unicodeString: letters) }
      event.post(tap: .cghidEventTap)
      if holding > 0 { try? await Task.sleep(for: .milliseconds(holding)) }
    }
    LettingGo.event(after: flags, from: source)?.post(tap: .cghidEventTap)
    try? await Task.sleep(for: .milliseconds(8))
  }
  private static func write(_ text: String) async {
    var letters = [UniChar]()
    for character in text {
      let next = Array(String(character).utf16)
      if letters.count + next.count > 20, !letters.isEmpty {
        await strike(0, [], letters)
        letters = []
      }
      letters += next
    }
    if !letters.isEmpty { await strike(0, [], letters) }
  }
  /// Like a mouse: it gets there, goes down and comes up. Some pop-ups ignore a click without the rest.
  private static func click(_ point: CGPoint, count: Int, secondary: Bool, _ flags: CGEventFlags) async {
    Mouse.send(.mouseMoved, point, flags: flags)
    try? await Task.sleep(for: .milliseconds(40))
    Mouse.send(secondary ? .rightMouseDown : .leftMouseDown, point, flags: flags, count: count)
    try? await Task.sleep(for: .milliseconds(60))
    Mouse.send(secondary ? .rightMouseUp : .leftMouseUp, point, flags: flags, count: count)
  }
}

/// Mission Control and the desktops beside this one, by the numbers macOS gives their shortcuts.
private enum Overview: Int {
  case windows = 32, app = 33, last = 79, next = 81
  /// As System Settings calls it.
  var title: String {
    switch self {
    case .windows: "Mission Control"
    case .app: "Application windows"
    case .last: "Move left a space"
    case .next: "Move right a space"
    }
  }
  /// The person's own choice, or the one it starts with. Nil when they turned it off.
  var shortcut: (CGKeyCode, CGEventFlags)? {
    let all = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys")
    let own = all?["\(rawValue)"] as? [String: Any]
    if (own?["enabled"] as? NSNumber)?.boolValue == false { return nil }
    if let keys = (own?["value"] as? [String: Any])?["parameters"] as? [NSNumber], keys.count == 3 {
      return (CGKeyCode(truncatingIfNeeded: keys[1].intValue), CGEventFlags(rawValue: keys[2].uint64Value))
    }
    let arrow = switch self { case .windows: kVK_UpArrow; case .app: kVK_DownArrow; case .last: kVK_LeftArrow; case .next: kVK_RightArrow }
    return (CGKeyCode(arrow), [.maskControl, .maskSecondaryFn])
  }
  /// The app in front has the whole display to itself.
  @MainActor static var isFull: Bool {
    guard let app = NSWorkspace.shared.frontmostApplication else { return false }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    return (ax.element("AXFocusedWindow") ?? ax.element("AXMainWindow"))?.attr("AXFullScreen") as? Bool == true
  }
  /// Mission Control and the windows of one app cover the display with a window of the Dock.
  static var isOpen: Bool {
    let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    let sizes = NSScreen.screens.map(\.frame.size)
    return windows.contains { window in
      guard window[kCGWindowOwnerName as String] as? String == "Dock", window[kCGWindowLayer as String] as? Int == 20,
        let frame = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) })
      else { return false }
      return sizes.contains(frame.size)
    }
  }
}
