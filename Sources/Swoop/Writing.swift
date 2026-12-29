import AppKit
import Policy

@MainActor
extension Session {
  /// Find the text box the user means. A page that is still loading gets a few seconds.
  func box(_ field: String?, words: String, current: Target, id: UUID) async throws -> Proposal {
    // The brain can see for itself when there is no box.
    let limit = ProcessInfo.processInfo.systemUptime + (pursuit == nil ? 7 : 1)
    let secret = field == Access.box
    let name = secret ? "password box" : field ?? "text box"
    if secret {
      sealed = true
      records.hideLastRequest()
    }
    guard !secret || Access.allows(.passwordBoxes) else {
      throw Problem("I don’t fill in password boxes. You can turn that on under Access in my menu.")
    }
    status = "Finding the " + name + "…"
    func proposal(_ item: Found, _ view: ViewState) -> Proposal {
      Proposal(
        action: .dictate, state: view, title: "Type in " + current.name, quick: quick,
        details: "Box · " + item.info.label + shown(words, in: item),
        box: item, words: words, said: name)
    }
    if field != nil, let (item, view) = remembered(name, current: current), !secret || item.element.protectedField {
      return proposal(item, view)
    }
    var problem: Error?
    while true {
      do {
        let view = try await snapshot(current, true)
        try check(id)
        absorb(view)
        let focus = current.app.element("AXFocusedUIElement")
        let boxes = view.entries.filter {
          ActionPolicy.fields.contains($0.info.role) && (!secret || $0.element.protectedField)
        }
        if secret, let only = boxes.first {
          guard boxes.count == 1 else { throw Problem("There is more than one password box here. Click into the right one first.") }
          return proposal(only, view)
        }
        let best = boxes.map { item in
          (
            item,
            Layouts.score(
              .init(
                role: item.info.role, label: item.info.label, frame: item.rect,
                focused: focus.map { CFEqual($0, item.element) } ?? false),
              field: field, window: view.frame, bundle: current.bundle)
          )
        }.max { $0.1 < $1.1 }
        if let best, best.1 >= 15 { return proposal(best.0, view) }
      } catch let error as Problem { problem = error }
      guard ProcessInfo.processInfo.systemUptime < limit else {
        throw problem
          ?? Problem("I couldn’t find a " + name + " in " + current.name + ".", gap: true)
      }
      try await Task.sleep(for: .milliseconds(300))
      try check(id)
    }
  }

  /// The words as the review shows them. A password is only dots.
  func shown(_ words: String, in box: Found) -> String {
    guard !words.isEmpty else { return "" }
    return "\n\n" + (box.element.protectedField ? String(repeating: "•", count: words.count) : words)
  }

  /// Come up with the words, then type them.
  func draft(_ task: String, field: String?, id: UUID) async throws {
    status = "Writing on this Mac…"
    let reply = try await think(
      Request(op: "ask", text: task + ". Return only the text itself, in one paragraph."))
    try check(id)
    let text = Session.oneLine(reply.text ?? "")
    guard !text.isEmpty, text.count <= 1200, ActionPolicy.clean(text), !Places.givesUp(text),
      !text.contains("LOOK:")
    else { throw Problem("I couldn’t write that. Tell me what it should say.") }
    sequence.insert(.write(text, field: field), at: 0)
  }
}

extension Desktop {
  /// Put the cursor in a box and check that it is there.
  static func focus(_ item: Found, in state: ViewState) async throws {
    let app = state.target.app
    func focused() -> Bool {
      guard let current = app.element("AXFocusedUIElement") else { return false }
      if CFEqual(current, item.element) { return true }
      // Some editors focus a text element inside the box.
      var parent = current.element("AXParent")
      for _ in 0..<6 {
        guard let el = parent else { return false }
        if CFEqual(el, item.element) { return !current.offHands }
        parent = el.element("AXParent")
      }
      return false
    }
    if focused() { return }
    if item.element.settable("AXFocused") {
      _ = AXUIElementSetAttributeValue(item.element, "AXFocused" as CFString, kCFBooleanTrue)
      for _ in 0..<12 {
        if focused() { return }
        try await Task.sleep(for: .milliseconds(30))
      }
    }
    // Click the box, but only if the box is really what is at that point.
    let center = CGPoint(x: item.rect.midX, y: item.rect.midY)
    var node = app.element(at: center)
    var inside = false
    for _ in 0..<8 {
      guard let el = node else { break }
      if CFEqual(el, item.element) {
        inside = true
        break
      }
      node = el.element("AXParent")
    }
    guard inside, state.target.valid else { throw Problem("I couldn’t put the cursor in that box.") }
    let pointer = CGEvent(source: nil)?.location
    for kind in [CGEventType.leftMouseDown, .leftMouseUp] {
      let event = CGEvent(mouseEventSource: nil, mouseType: kind, mouseCursorPosition: center, mouseButton: .left)
      event?.flags = []
      event?.post(tap: .cghidEventTap)
    }
    if let pointer { CGWarpMouseCursorPosition(pointer) }
    for _ in 0..<15 {
      if focused() { return }
      try await Task.sleep(for: .milliseconds(30))
    }
    throw Problem("I couldn’t put the cursor in that box.")
  }
}
