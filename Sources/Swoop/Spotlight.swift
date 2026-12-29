import AppKit
import Carbon.HIToolbox
import Policy

/// Opens apps the way a person does: Spotlight, the app's name, Return. Return is only
/// pressed when Spotlight's selected result is that app. Anything else closes Spotlight and
/// the app is opened directly.
@MainActor
enum Spotlight {
  /// macOS 27 moved Spotlight into the Siri AI app. Earlier versions run it on its own.
  static let bundles = ["com.apple.campo", "com.apple.Spotlight"]
  private static let link = URL(string: "spotlight:")!
  /// How the last attempt went, for the live check.
  private(set) static var note = ""

  /// The user's own Spotlight shortcut, or Command-Space. Nil when it is turned off.
  private static var shortcut: (key: CGKeyCode, flags: CGEventFlags)? {
    let keys = UserDefaults(suiteName: "com.apple.symbolichotkeys")?
      .dictionary(forKey: "AppleSymbolicHotKeys")
    guard let entry = keys?["64"] as? [String: Any] else {
      return (CGKeyCode(kVK_Space), .maskCommand)
    }
    guard entry["enabled"] as? Bool != false else { return nil }
    guard let value = entry["value"] as? [String: Any],
      let numbers = value["parameters"] as? [Int], numbers.count == 3
    else { return (CGKeyCode(kVK_Space), .maskCommand) }
    return (CGKeyCode(numbers[1]), CGEventFlags(rawValue: UInt64(numbers[2])))
  }
  private static var app: AXUIElement? {
    guard
      let app = bundles.lazy.compactMap({
        NSRunningApplication.runningApplications(withBundleIdentifier: $0).first
      }).first
    else { return nil }
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    AXUIElementSetMessagingTimeout(ax, 0.15)
    return ax
  }
  /// The user's shortcut, or the system's own spotlight: link when the shortcut is off.
  private static func summon() -> Bool {
    if let shortcut {
      press(shortcut.key, shortcut.flags)
      return true
    }
    guard let handler = NSWorkspace.shared.urlForApplication(toOpen: link),
      handler.path.hasPrefix("/System/"),
      bundles.contains(Bundle(url: handler)?.bundleIdentifier ?? "")
    else { return false }
    return NSWorkspace.shared.open(link)
  }
  private static func press(_ key: CGKeyCode, _ flags: CGEventFlags = [], to pid: pid_t? = nil) {
    for down in [true, false] {
      let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
      event?.flags = flags
      if let pid { event?.postToPid(pid) } else { event?.post(tap: .cghidEventTap) }
    }
    if pid == nil { LettingGo.event(after: flags)?.post(tap: .cghidEventTap) }
  }
  private static func field(_ app: AXUIElement) -> AXUIElement? {
    guard let focus = app.element("AXFocusedUIElement"),
      ActionPolicy.fields.contains(focus.text("AXRole"))
    else { return nil }
    return focus
  }
  private static func wait(_ seconds: Double, _ ready: () -> Bool) async -> Bool {
    let limit = ProcessInfo.processInfo.systemUptime + seconds
    while ProcessInfo.processInfo.systemUptime < limit {
      if ready() { return true }
      try? await Task.sleep(for: .milliseconds(25))
    }
    return ready()
  }
  /// The first result's name. Spotlight completes the typed text to its best match too.
  private static func best(_ app: AXUIElement, _ name: String) -> Bool {
    let wanted = Rules.normal(name)
    var queue = (app.attr("AXWindows") as? [AXUIElement]) ?? []
    var pos = 0
    while pos < queue.count, pos < 260 {
      let el = queue[pos]
      pos += 1
      let role = el.text("AXRole")
      if el.attr("AXSelected") as? Bool == true, holds(el, wanted) { return true }
      for key in ["AXSelectedRows", "AXSelectedChildren"] {
        if let rows = el.attr(key) as? [AXUIElement], let row = rows.first, holds(row, wanted) {
          return true
        }
      }
      if ActionPolicy.fields.contains(role) { continue }
      queue += ((el.attr("AXChildren") as? [AXUIElement]) ?? []).prefix(40)
    }
    return false
  }
  private static func holds(_ row: AXUIElement, _ wanted: String) -> Bool {
    var queue = [row]
    var pos = 0
    while pos < queue.count, pos < 24 {
      let el = queue[pos]
      pos += 1
      for text in [el.label, el.text("AXValue")] {
        let name = Rules.normal(text)
        if name == wanted || name == wanted + " application" || name == wanted + " app" {
          return true
        }
      }
      queue += ((el.attr("AXChildren") as? [AXUIElement]) ?? []).prefix(12)
    }
    return false
  }

  static func open(_ choice: AppChoice) async -> NSRunningApplication? {
    note = ""
    guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(), let app, let pid = app.process
    else {
      note = "unavailable"
      return nil
    }
    func close() async {
      if field(app) != nil { press(CGKeyCode(kVK_Escape), to: pid) }
      _ = await wait(0.3) { field(app) == nil }
      if field(app) != nil { press(CGKeyCode(kVK_Escape), to: pid) }
    }
    guard field(app) != nil || summon() else {
      note = "turned off"
      return nil
    }
    guard await wait(1.2, { field(app) != nil }), let box = field(app) else {
      note = "no search field"
      return nil
    }
    // Replace whatever was typed last time.
    if AXUIElementSetAttributeValue(box, "AXValue" as CFString, choice.name as CFString)
      != .success || !Rules.normal(box.text("AXValue")).hasPrefix(Rules.normal(choice.name))
    {
      press(CGKeyCode(kVK_ANSI_A), .maskCommand, to: pid)
      let characters = Array(choice.name.utf16)
      for down in [true, false] {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
        event?.flags = []
        event?.keyboardSetUnicodeString(
          stringLength: characters.count, unicodeString: characters)
        event?.postToPid(pid)
      }
    }
    guard await wait(1.4, { best(app, choice.name) }) else {
      note = "no matching result"
      await close()
      return nil
    }
    press(CGKeyCode(kVK_Return), to: pid)
    let opened = await wait(4) {
      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == choice.bundle
    }
    guard opened, let running = NSWorkspace.shared.frontmostApplication else {
      note = "not in front"
      await close()
      return nil
    }
    note = "opened"
    return running
  }

  /// Roles and depths only, to see how this macOS version builds the panel.
  static func outline() async -> [String] {
    guard let app, let pid = app.process else { return ["unavailable"] }
    guard summon() else { return ["turned off"] }
    guard await wait(2.5, { field(app) != nil }) else {
      let focus = app.element("AXFocusedUIElement")?.text("AXRole") ?? "none"
      let windows = (app.attr("AXWindows") as? [AXUIElement]) ?? []
      return [
        "no field · focus=\(focus) windows="
          + windows.map { $0.text("AXRole") + "/" + $0.text("AXSubrole") }.joined(separator: ",")
      ]
    }
    var lines = ["field settable=\(field(app)?.settable("AXValue") ?? false)"]
    let characters = Array("TextEdit".utf16)
    if let box = field(app) {
      let set = AXUIElementSetAttributeValue(box, "AXValue" as CFString, "TextEdit" as CFString)
      lines.append("set=\(set.rawValue) value=\(box.text("AXValue") == "TextEdit")")
      if box.text("AXValue") != "TextEdit" {
        for down in [true, false] {
          let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: down)
          event?.keyboardSetUnicodeString(
            stringLength: characters.count, unicodeString: characters)
          event?.postToPid(pid)
        }
      }
    }
    try? await Task.sleep(for: .milliseconds(900))
    var queue = ((app.attr("AXWindows") as? [AXUIElement]) ?? []).map { ($0, 0) }
    var pos = 0
    while pos < queue.count, pos < 160 {
      let (el, depth) = queue[pos]
      pos += 1
      let mine = [el.label, el.text("AXValue")].contains { Rules.normal($0).contains("textedit") }
      lines.append(
        String(repeating: " ", count: depth) + el.text("AXRole") + "/" + el.text("AXSubrole")
          + (el.attr("AXSelected") as? Bool == true ? " selected" : "")
          + ((el.attr("AXSelectedRows") as? [AXUIElement])?.isEmpty == false ? " rows" : "")
          + ((el.attr("AXSelectedChildren") as? [AXUIElement])?.isEmpty == false ? " kids" : "")
          + (mine ? " match" : ""))
      queue += ((el.attr("AXChildren") as? [AXUIElement]) ?? []).prefix(30).map { ($0, depth + 1) }
    }
    press(CGKeyCode(kVK_Escape), to: pid)
    try? await Task.sleep(for: .milliseconds(250))
    if field(app) != nil { press(CGKeyCode(kVK_Escape), to: pid) }
    return lines
  }
}
