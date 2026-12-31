import AppKit
import Carbon.HIToolbox
import Policy

/// Types into one app's text box while the user speaks. It never sends a plain Return, Tab or
/// any shortcut, and it stops if the box becomes a protected field. A new line in a web page is
/// Shift-Return, which chat boxes treat as a line break and not as send. In Messages no key is pressed for it.
@MainActor
final class Typist {
  let target: Target
  private var field: AXUIElement
  private let label: String
  /// Ordinary Mac text fields accept text directly. Web pages need key events.
  private var direct: Bool
  private var pieces = [String]()
  private var current = ""
  private var held = ""
  private var confirmed = false
  private var stays: (() throws -> Void)?
  var waiting: Bool { !held.isEmpty }
  /// The text right before the cursor.
  var before: String? { field.before(60) }
  var total: String { pieces.joined() + current }
  var summary: String {
    let words = total.split(separator: " ").count
    guard words > 0 else { return "Nothing was typed." }
    return "Typed \(words) \(words == 1 ? "word" : "words") in " + target.name + "."
      + (confirmed ? "" : " Check it, since this app doesn’t show me its text.")
      + " Nothing was sent."
  }

  /// The user put the cursor there and pressed Fn, so a terminal is fine too. Passwords never are.
  private let dictated: Bool

  init(_ target: Target, field: AXUIElement, label: String, dictated: Bool = false) {
    self.target = target
    self.dictated = dictated
    self.field = field
    self.label = label
    direct = !target.web && field.settable("AXSelectedText")
  }

  /// Something is asking for a password right now, so what was said may be one.
  static var nearPassword: Bool {
    if IsSecureEventInputEnabled() { return true }
    guard let front = Target(NSWorkspace.shared.frontmostApplication), let focus = front.app.element("AXFocusedUIElement") else { return false }
    return secret(focus)
  }
  private static func secret(_ field: AXUIElement) -> Bool {
    let kind = (field.text("AXRole") + field.text("AXSubrole")).lowercased()
    guard !kind.contains("secure"), !kind.contains("password"), field.attr("AXProtectedContent") as? Bool != true
    else { return true }
    return ActionPolicy.secret(field.label + " " + field.text("AXIdentifier") + " " + field.text("AXPlaceholderValue"))
  }
  /// A box the user can type in that isn't for a password.
  static func takesText(_ field: AXUIElement) -> Bool {
    (ActionPolicy.fields.contains(field.text("AXRole")) || field.settable("AXSelectedText")) && !secret(field)
  }

  /// True when typing would land in the user's box. False means another app or window is in front.
  private func ready() throws -> Bool {
    guard !IsSecureEventInputEnabled() || (!dictated && Access.allows(.passwordBoxes)) else {
      throw Problem("A password field is in use, so I stopped typing.")
    }
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
      let focus = target.app.element("AXFocusedUIElement"), focus.isPart(of: target)
    else { return false }
    guard !(dictated ? Self.secret(focus) : focus.offHands) else {
      throw Problem("I don’t type into protected fields.")
    }
    if CFEqual(focus, field) { return true }
    // Like the Mac's own dictation, follow the cursor to another box in this app.
    guard ActionPolicy.fields.contains(focus.text("AXRole")) else { return false }
    field = focus
    direct = !target.web && focus.settable("AXSelectedText")
    return true
  }

  func type(_ text: String) async throws {
    guard ActionPolicy.clean(text.replacingOccurrences(of: "\n", with: " ")) else {
      throw Problem("I only type plain words.")
    }
    // A one-line box has no second line.
    held += field.text("AXRole") == "AXTextArea" || Desktop.isMessageBox(field, in: target) ? text : text.replacingOccurrences(of: "\n", with: " ")
    // Keep the words until the user comes back to the box.
    guard try ready() else { return }
    var words = held
    guard !words.isEmpty else { return }
    held = ""
    if current.isEmpty { words = spaced(words) }
    try await insert(words)
    current += words
  }
  /// Take back the end of this stretch and type the right words.
  func fix(_ count: Int, _ text: String) async throws {
    guard ActionPolicy.clean(text), !text.contains(where: \.isNewline) else {
      throw Problem("I only type plain words.")
    }
    if !held.isEmpty {
      held = String(held.dropLast(count)) + text
      return
    }
    let old = String(current.suffix(count))
    guard try ready() else {
      // Leave the words that are there. The user is somewhere else.
      return
    }
    if !old.isEmpty {
      guard await settled(old) else { return }
      try await remove(old)
      current.removeLast(old.count)
    }
    guard !text.isEmpty else { return }
    let words = current.isEmpty && old.isEmpty ? spaced(text) : text
    try await insert(words)
    current += words
  }
  /// Key events may still be on their way to the box, so give them a moment.
  private func settled(_ text: String) async -> Bool {
    for _ in 0..<12 {
      if shows(text) { return true }
      try? await Task.sleep(for: .milliseconds(30))
    }
    return shows(text)
  }
  private func shows(_ text: String) -> Bool {
    field.before(text.utf16.count).map { $0.filter { !$0.isWhitespace } }
      == text.filter { !$0.isWhitespace }
  }
  /// Remember where a pause was, so “scratch that” removes one stretch.
  func mark() {
    guard !current.isEmpty else { return }
    pieces.append(current)
    current = ""
  }
  func scratch() async throws {
    mark()
    held = ""
    guard let last = pieces.last else { return }
    guard try ready() else { throw Problem("Click back into " + target.name + " first.") }
    try await remove(last)
    pieces.removeLast()
  }
  func replace(with text: String) async throws {
    mark()
    guard try ready() else { throw Problem("Click back into " + target.name + " first.") }
    let old = total
    let space = old.hasPrefix(" ") ? " " : ""
    try await remove(old)
    pieces = []
    try await insert(space + text)
    pieces = [space + text]
  }

  /// Put new text in place of everything in the box. ⌘Z brings the old text back in most apps.
  func overwrite(_ text: String) async throws {
    guard ActionPolicy.clean(text.replacingOccurrences(of: "\n", with: " ")) else { throw Problem("I only type plain words.") }
    guard try ready() else { throw Problem("Click back into " + target.name + " first.") }
    if let size = field.length, size > 0 {
      var range = CFRange(location: 0, length: size)
      if let all = AXValueCreate(.cfRange, &range) {
        AXUIElementSetAttributeValue(field, "AXSelectedTextRange" as CFString, all)
      }
      func selected() -> Bool { field.text("AXSelectedText").utf16.count >= size - 2 }
      if !selected() { post(key: CGKeyCode(kVK_ANSI_A), flags: .maskCommand) }
      for _ in 0..<15 where !selected() { try await Task.sleep(for: .milliseconds(30)) }
      guard selected(), try ready() else { throw Problem("I couldn’t select the old text, so I left it as it was.") }
    }
    let isOneLine = field.text("AXRole") == "AXTextField" && !Desktop.isMessageBox(field, in: target)
    try await insert(isOneLine ? text.replacingOccurrences(of: "\n", with: " ") : text)
    pieces = []
    current = text
  }

  /// Put a password in place of what is in a protected box, exactly as it is. False when the box shows
  /// another number of characters. Nothing is remembered. `stays` throws once it doesn't belong there any more.
  func fill(_ text: String, while stays: (() throws -> Void)? = nil) async throws -> Bool {
    guard ActionPolicy.clean(text) else { throw Problem("I only type plain words.") }
    self.stays = stays
    defer { self.stays = nil }
    guard try ready(), field.protectedField else { throw Problem("The password box isn’t in front any more.") }
    if field.length != 0 {
      post(key: CGKeyCode(kVK_ANSI_A), flags: .maskCommand)
      try await Task.sleep(for: .milliseconds(90))
      guard try ready(), field.protectedField else { throw Problem("The password box isn’t in front any more.") }
    }
    try stays?()
    try await insert(text)
    for _ in 0..<15 {
      guard let length = field.length else { return true }
      if length == text.utf16.count { return true }
      try await Task.sleep(for: .milliseconds(30))
    }
    return false
  }

  /// One space between existing text and new text, none in an empty box.
  private func spaced(_ words: String) -> String {
    let bare = words.hasPrefix(" ") ? String(words.dropFirst()) : words
    if let first = bare.first, first.isNewline || ",.?!:;…)”".contains(first) { return bare }
    guard let before = field.before(1) else { return total.isEmpty ? bare : " " + bare }
    guard let last = before.last else { return bare }
    return last.isWhitespace || "(“".contains(last) ? bare : " " + bare
  }
  private func insert(_ text: String) async throws {
    let size = field.length
    if direct {
      let cursor = field.value("AXSelectedTextRange", .cfRange, CFRange())
      if AXUIElementSetAttributeValue(field, "AXSelectedText" as CFString, text as CFString)
        == .success
      {
        let after = field.value("AXSelectedTextRange", .cfRange, CFRange())
        if field.length != size || after?.location != cursor?.location {
          confirmed = true
          return
        }
      }
      // The field said yes and did nothing, so use key events from now on.
      direct = false
    }
    if text.contains("\n"), Desktop.isMessageBox(field, in: target) {
      if try await place(text) { return }
      // Return with any other key could send the first line on its own.
      if target.bundle == "com.apple.MobileSMS" { return try await keys(text.replacingOccurrences(of: "\n", with: " ")) }
    }
    try await keys(text)
    guard !confirmed, let size else { return }
    for _ in 0..<10 {
      if field.length != size {
        confirmed = true
        return
      }
      try await Task.sleep(for: .milliseconds(30))
    }
  }
  /// Writes lines into a message box without a single key, so nothing can be sent by it. False when the box doesn't
  /// take it, and then it is as it was.
  private func place(_ text: String) async throws -> Bool {
    guard field.settable("AXValue"), let old = field.attr("AXValue") as? String,
      // A picture between the words would be lost.
      !old.contains("\u{FFFC}"),
      let cursor = field.value("AXSelectedTextRange", .cfRange, CFRange()), cursor.location >= 0, cursor.length >= 0,
      cursor.location + cursor.length <= old.utf16.count
    else { return false }
    let new = (old as NSString).replacingCharacters(in: NSRange(location: cursor.location, length: cursor.length), with: text)
    guard AXUIElementSetAttributeValue(field, "AXValue" as CFString, new as CFString) == .success else { return false }
    for _ in 0..<15 where field.text("AXValue") != new { try await Task.sleep(for: .milliseconds(30)) }
    guard field.text("AXValue") != old || new == old else { return false }
    confirmed = true
    var end = CFRange(location: cursor.location + text.utf16.count, length: 0)
    if let value = AXValueCreate(.cfRange, &end) { AXUIElementSetAttributeValue(field, "AXSelectedTextRange" as CFString, value) }
    return true
  }
  /// Delete text only after reading that it is still there, right before the cursor.
  private func remove(_ text: String) async throws {
    let count = text.utf16.count
    guard await settled(text) else {
      throw Problem("The text changed, so I left it. Press ⌘Z to undo.")
    }
    if direct, let cursor = field.value("AXSelectedTextRange", .cfRange, CFRange()),
      cursor.length == 0
    {
      var range = CFRange(location: cursor.location - count, length: count)
      if let value = AXValueCreate(.cfRange, &range),
        AXUIElementSetAttributeValue(field, "AXSelectedTextRange" as CFString, value) == .success,
        AXUIElementSetAttributeValue(field, "AXSelectedText" as CFString, "" as CFString)
          == .success
      {
        return
      }
    }
    for n in 0..<text.count {
      if n % 20 == 0 {
        guard try ready() else { throw Problem("The box changed, so I stopped.") }
      }
      post(key: CGKeyCode(kVK_Delete))
      if n % 20 == 19 { try await Task.sleep(for: .milliseconds(8)) }
    }
  }

  private func keys(_ text: String) async throws {
    let lines = text.components(separatedBy: "\n")
    for (n, line) in lines.enumerated() {
      if n > 0 {
        try await Task.sleep(for: .milliseconds(12))
        guard try ready() else { throw Problem("The box changed, so I stopped.") }
        post(key: CGKeyCode(kVK_Return), flags: .maskShift)
        try await Task.sleep(for: .milliseconds(12))
      }
      try await line.isEmpty ? () : strokes(line)
    }
  }
  /// How many bursts in a row never showed up in the box's length.
  private var silent = 0
  private func strokes(_ text: String) async throws {
    var chunk = [UniChar]()
    for character in text {
      let units = Array(String(character).utf16)
      if chunk.count + units.count > 20 {
        try await burst(chunk)
        chunk = []
      }
      chunk += units
    }
    if !chunk.isEmpty { try await burst(chunk) }
  }
  /// On a busy Mac an app can take two quick bursts in the wrong order, so each one has to show up
  /// before the next goes out. An app that doesn't say how much text it holds gets a short pause.
  private func burst(_ units: [UniChar]) async throws {
    try stays?()
    let size = silent < 2 ? field.length : nil
    post(characters: units)
    guard let size else { return try await Task.sleep(for: .milliseconds(12)) }
    for _ in 0..<20 {
      if let now = field.length, now >= size + units.count {
        silent = 0
        return
      }
      try await Task.sleep(for: .milliseconds(4))
    }
    silent += 1
  }
  /// Events go to this app's process only, never to whatever is in front.
  private func post(key: CGKeyCode = 0, characters: [UniChar]? = nil, flags: CGEventFlags = []) {
    for down in [true, false] {
      guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else {
        return
      }
      event.flags = flags
      if let characters {
        event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
      }
      event.postToPid(target.pid)
    }
  }
}

extension AXUIElement {
  /// How much text a field holds. The text itself isn't kept.
  var length: Int? {
    attr("AXNumberOfCharacters") as? Int ?? (attr("AXValue") as? String)?.utf16.count
  }
  /// The characters just before the cursor.
  func before(_ count: Int) -> String? {
    guard let cursor = value("AXSelectedTextRange", .cfRange, CFRange()), cursor.location >= 0
    else { return nil }
    let size = min(cursor.location, count)
    guard size > 0 else { return "" }
    var range = CFRange(location: cursor.location - size, length: size)
    var found: CFTypeRef?
    if let value = AXValueCreate(.cfRange, &range),
      AXUIElementCopyParameterizedAttributeValue(
        self, "AXStringForRange" as CFString, value, &found) == .success, let text = found as? String
    {
      return text
    }
    guard let all = attr("AXValue") as? String, all.utf16.count >= cursor.location else {
      return nil
    }
    return (all as NSString).substring(with: NSRange(location: range.location, length: size))
  }
}
