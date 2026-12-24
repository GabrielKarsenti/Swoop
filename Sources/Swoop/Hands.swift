import AppKit
import Carbon.HIToolbox
import Policy

/// Notices when the person uses the mouse or keyboard, so Swoop can step aside.
@MainActor
final class Driver {
  private var monitor: Any?
  private var last = -100.0
  private var travel = 0.0
  private var moved = 0.0
  var isOn: Bool { monitor != nil }

  func start() {
    guard monitor == nil else { return }
    last = -100
    monitor = NSEvent.addGlobalMonitorForEvents(matching: [
      .mouseMoved, .leftMouseDown, .rightMouseDown, .leftMouseDragged, .scrollWheel, .keyDown,
    ]) { [weak self] event in
      // Swoop's own clicks and keys carry its process ID. The person's carry none.
      let sender = event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0
      guard sender == 0 else { return }
      let kind = event.type
      let distance = hypot(event.deltaX, event.deltaY)
      MainActor.assumeIsolated { self?.saw(kind, distance) }
    }
  }
  func stop() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
  }
  #if LAB
    func nudge() { last = ProcessInfo.processInfo.systemUptime }
  #endif
  private func saw(_ kind: NSEvent.EventType, _ distance: Double) {
    let now = ProcessInfo.processInfo.systemUptime
    if kind == .mouseMoved {
      // A bump of the desk isn't a request to take over.
      if now - moved > 0.5 { travel = 0 }
      moved = now
      travel += distance
      guard travel > 40 else { return }
    }
    last = now
  }
  /// Seconds since the person last did something.
  var idle: Double { ProcessInfo.processInfo.systemUptime - last }
}

extension Desktop {
  private static let codes: [String: Int] = [
    "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
    "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
    "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
    "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
    "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
    "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
    "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8,
    "9": kVK_ANSI_9, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "-": kVK_ANSI_Minus,
    "=": kVK_ANSI_Equal, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash,
    ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave,
    "return": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab, "space": kVK_Space,
    "delete": kVK_Delete, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow,
    "right": kVK_RightArrow, "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "home": kVK_Home,
    "end": kVK_End,
  ]
  /// Press a key in one app only.
  static func press(_ key: Key, in target: Target) throws {
    guard let code = codes[key.name] else { throw Problem("I don’t know that key.") }
    guard Access.allows(.passwordBoxes)
      || (!IsSecureEventInputEnabled() && target.app.element("AXFocusedUIElement")?.protectedField != true)
    else { throw Problem("A password field is in use, so I stopped.") }
    var flags = CGEventFlags()
    if key.command { flags.insert(.maskCommand) }
    if key.shift { flags.insert(.maskShift) }
    if key.option { flags.insert(.maskAlternate) }
    if key.control { flags.insert(.maskControl) }
    for down in [true, false] {
      guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
      else { throw Problem("Couldn’t press that key.") }
      event.flags = flags
      event.postToPid(target.pid)
    }
  }

  /// Click a point and put the pointer back.
  static func click(_ point: CGPoint) {
    let pointer = CGEvent(source: nil)?.location
    for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
      CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    }
    if let pointer { CGWarpMouseCursorPosition(pointer) }
  }
  /// The control at a point, looking up from the innermost element.
  static func control(at point: CGPoint, in target: Target) -> (role: String, label: String, element: AXUIElement)? {
    var node = target.app.element(at: point)
    for _ in 0..<6 {
      guard let el = node else { return nil }
      let role = el.text("AXRole")
      if ActionPolicy.buttons.contains(role) || ActionPolicy.fields.contains(role) {
        return (role, el.label, el)
      }
      if role == "AXWindow" { return nil }
      node = el.element("AXParent")
    }
    return nil
  }

  /// Follow a menu path such as File › New Tab. Titles must match, apart from “…”.
  static func menu(_ path: [String], in target: Target) throws -> AXUIElement {
    func plain(_ text: String) -> String { Rules.normal(text) }
    guard var level = target.app.element("AXMenuBar") else {
      throw Problem("This app has no menu bar I can use.")
    }
    for (depth, name) in path.enumerated() {
      var items = level.attr("AXChildren") as? [AXUIElement] ?? []
      if items.count == 1, items[0].text("AXRole") == "AXMenu" {
        items = items[0].attr("AXChildren") as? [AXUIElement] ?? []
      }
      let same = items.prefix(200).filter { plain($0.text("AXTitle")) == plain(name) }
      guard let next = same.first, same.count == 1 else {
        let near = items.map { $0.text("AXTitle") }.filter { !$0.isEmpty }.prefix(30)
        throw Problem("No “" + name + "” there. That menu has: " + near.joined(separator: ", "))
      }
      if depth == path.count - 1 {
        guard next.attr("AXEnabled") as? Bool != false, next.pressable,
          (next.attr("AXChildren") as? [AXUIElement] ?? []).isEmpty
        else { throw Problem("“" + name + "” is off right now.") }
        return next
      }
      level = next
    }
    throw Problem("Name a menu and an item.")
  }

  /// What the box with the cursor holds. Shown to the user before sending.
  static func pending(in target: Target) -> (field: AXUIElement, label: String, text: String)? {
    guard let field = target.app.element("AXFocusedUIElement"), field.process == target.pid,
      !field.protectedField, ActionPolicy.fields.contains(field.text("AXRole"))
    else { return nil }
    if shell(field, in: target) {
      // A terminal's box holds everything it ever printed. Return runs its last line.
      let line = lastLine(field)
      return asksPassword(line) && !Access.allows(.passwordBoxes) ? nil : (field, field.label, line)
    }
    return (field, field.label, field.text("AXValue").trimmingCharacters(in: .whitespacesAndNewlines))
  }
  /// Whether typing here goes to a command line, in a terminal or in an editor such as VS Code.
  static func shell(_ field: AXUIElement, in target: Target) -> Bool {
    ActionPolicy.isTerminal(target.bundle)
      || (target.web && (" " + Rules.normal(field.label) + " ").contains(" terminal "))
  }
  static func lastLine(_ field: AXUIElement) -> String {
    let near = field.before(2000) ?? ""
    let text = near.isEmpty ? String(field.text("AXValue").suffix(2000)) : near
    return text.components(separatedBy: .newlines).last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }?
      .trimmingCharacters(in: .whitespaces) ?? ""
  }
  /// “Password:” in a terminal has no protected box around it.
  static func asksPassword(_ line: String) -> Bool {
    let tail = line.lowercased().trimmingCharacters(in: .whitespaces)
    return tail.hasSuffix(":") && ["password", "passphrase", "passcode", "pin", "code", "token"].contains { tail.contains($0) }
  }
  /// A browser's own box, such as the address bar, instead of one in the page.
  static func outsidePage(_ field: AXUIElement, in target: Target) -> Bool {
    guard Sites.known.contains(target.bundle) else { return false }
    var node = field.element("AXParent")
    for _ in 0..<60 {
      guard let parent = node else { return true }
      let role = parent.text("AXRole")
      if role == "AXWebArea" { return false }
      if role == "AXWindow" { return true }
      node = parent.element("AXParent")
    }
    return false
  }
  static func searching(_ field: AXUIElement) -> Bool {
    let words = Set(
      Rules.normal(field.label + " " + field.text("AXIdentifier")).split(separator: " ").map(String.init))
    return field.text("AXRole") == "AXSearchField" || field.text("AXSubrole") == "AXSearchField"
      || !words.isDisjoint(with: ["search", "address", "url", "find", "filter"])
      // Return in a “To” box picks the person.
      || (field.text("AXRole") != "AXTextArea" && !words.isDisjoint(with: ["to", "recipients", "cc", "bcc", "guests", "invitees"]))
  }
}

extension Desktop {
  /// Clicking an app's icon gives it a window again. This does the same.
  static func reopen(_ url: URL) async throws {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = true
    config.promptsUserIfNeeded = false
    let running = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
    for _ in 0..<20 {
      if Target(running)?.windowless != true { return }
      try await Task.sleep(for: .milliseconds(100))
    }
  }
}

extension Desktop {
  /// Keys, clicks at a point, menu paths and sending. Each looks at the app again first.
  static func handle(_ request: Proposal, _ state: ViewState) async throws -> Outcome {
    let target = state.target
    guard target.eligible, target.valid,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
    else { throw Problem(target.name + " isn’t in front anymore.") }
    switch request.action {
    case .key(let key):
      let field = pending(in: target)
      switch key.care(inField: field != nil, searching: field.map { searching($0.field) } ?? false) {
      case .free, .asked: break
      case .delete where request.yes == .delete: break
      case .act where request.yes != nil: break
      default: throw Problem("I can’t press " + key.title + " there.")
      }
      try press(key, in: target)
      return Outcome("Pressed " + key.title + " in " + target.name + ".")
    case .click(let label):
      guard let spot = request.spot, let frame = state.window.bounds, frame == state.frame,
        frame.contains(spot)
      else { throw Problem("The window moved. Look again.") }
      // Another window, or Swoop's own pill, may be on top of that spot.
      guard let top = AXUIElementCreateSystemWide().element(at: spot), top.process == target.pid else {
        throw Problem("Something is covering that spot.")
      }
      guard !top.offHands else { throw Problem("That’s a password box. You have to fill it in yourself.") }
      if let real = control(at: spot, in: target), !real.label.isEmpty,
        ActionPolicy.care(label: real.label).rawValue > ActionPolicy.care(label: label).rawValue
      {
        throw Problem("That spot is “" + real.label + "”, so I didn’t click it.")
      }
      clear()
      click(spot)
      return Outcome("Clicked “" + label + "” in " + target.name + ".")
    case .pick(let path):
      let item = try menu(path, in: target)
      guard let seen = request.menuItem, CFEqual(seen, item),
        AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
      else { throw Problem("That menu changed.") }
      return Outcome("Chose " + path.joined(separator: " › ") + " in " + target.name + ".")
    case .send:
      guard request.yes != nil, let key = request.key else { throw Problem("Say “send it” first.") }
      guard let field = pending(in: target) else {
        throw Problem("The cursor left the text box, so I didn’t send anything.")
      }
      if shell(field.field, in: target) {
        guard field.text == request.details else { throw Problem("The command changed, so I didn’t run it.") }
        try press(key, in: target)
        return Outcome("Ran it in " + target.name + ".")
      }
      // From the address bar, a Send button in the page belongs to something else.
      let button = outsidePage(field.field, in: target) ? nil : sendButton(near: field.field)
      if request.agreed, outsidePage(field.field, in: target) { throw Problem("The cursor left the chat.") }
      guard button != nil || sends(target) || searching(field.field) || request.agreed else {
        throw Problem("I don’t see a way to send in " + target.name + ".")
      }
      let size = field.field.length ?? 0
      if let button {
        guard AXUIElementPerformAction(button, kAXPressAction as CFString) == .success else {
          throw Problem("The Send button didn’t respond. Nothing was sent.")
        }
      } else {
        try press(key, in: target)
      }
      for _ in 0..<20 {
        try await Task.sleep(for: .milliseconds(75))
        // The box empties, or goes away, once the message is on its way.
        if (field.field.length ?? 0) < max(size, 1) { return Outcome("Sent in " + target.name + ".") }
      }
      if request.agreed {
        throw Problem("The message is typed but still in the box. Send it with “send N”, using the number of the chat’s Send button.")
      }
      return Outcome("Pressed send in " + target.name + ". Check that it went.")
    default: throw Problem("Unsupported operation.")
    }
  }
  /// Apps where Return sends what is in the box.
  private static func sends(_ target: Target) -> Bool {
    target.web && !Sites.known.contains(target.bundle)
      || ["com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram"].contains(target.bundle)
  }
  /// The app's own Send button, looking outward from the box.
  static func sendButton(near field: AXUIElement) -> AXUIElement? {
    var node = field.element("AXParent")
    var seen = Set<AXUIElement>()
    for _ in 0..<9 {
      guard let parent = node, parent.text("AXRole") != "AXWindow" else { return nil }
      var queue = [parent]
      var pos = 0
      while pos < queue.count, pos < 180 {
        let el = queue[pos]
        pos += 1
        guard seen.insert(el).inserted else { continue }
        if el.text("AXRole") == "AXButton" {
          let name = Rules.normal(el.label)
          if name == "send" || ["send message", "send prompt", "send enter", "send ⌘enter", "send now", "submit"].contains(where: name.hasPrefix),
            el.attr("AXEnabled") as? Bool != false, el.pressable
          {
            return el
          }
        } else {
          queue += (el.attr("AXChildren") as? [AXUIElement] ?? []).prefix(60)
        }
      }
      node = parent.element("AXParent")
    }
    return nil
  }
}
