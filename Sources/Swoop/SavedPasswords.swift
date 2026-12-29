import AppKit
import Policy
import os

extension AXUIElement {
  /// macOS itself hides what is typed here. A box that is only called “Password” isn't enough.
  var isSecure: Bool { text("AXRole") == "AXSecureTextField" || text("AXSubrole") == "AXSecureTextField" }
  /// The pages this is on, the innermost first, as the browser gives them. Nil when that can't be read to the end.
  var pages: [URL]? {
    var pages = [URL]()
    var node = element("AXParent")
    for _ in 0..<400 {
      guard let el = node else { return nil }
      switch el.text("AXRole") {
      case "AXWebArea": pages.append(el.attr("AXURL") as? URL ?? URL(string: "about:blank")!)
      case "AXWindow", "AXSheet": return pages
      default: break
      }
      node = el.element("AXParent")
    }
    return nil
  }
  /// The page this is on, without anything around it.
  fileprivate var page: AXUIElement? {
    var node = element("AXParent")
    for _ in 0..<400 {
      guard let el = node, el.text("AXRole") != "AXWindow" else { return nil }
      if el.text("AXRole") == "AXWebArea" { return el }
      node = el.element("AXParent")
    }
    return nil
  }
  /// All text boxes of a page, in one question to the browser. Nil if it can't answer that.
  fileprivate var textBoxes: [AXUIElement]? {
    let ask: [String: Any] = ["AXSearchKey": "AXTextFieldSearchKey", "AXResultsLimit": 200, "AXDirection": "AXDirectionNext"]
    var result: CFTypeRef?
    guard AXUIElementCopyParameterizedAttributeValue(self, "AXUIElementsForSearchPredicate" as CFString, ask as CFDictionary, &result) == .success else { return nil }
    return result as? [AXUIElement]
  }
}

/// The boxes Swoop typed a saved password in. If one of them stops hiding it, say because somebody pressed
/// “Show password”, no picture is taken there and nothing is read from it.
enum Filled {
  private struct Box {
    let element: AXUIElement
    let window: AXUIElement
    let page: AXUIElement?
    let pid: pid_t
    let length: Int
  }
  private static let boxes = OSAllocatedUnfairLock(uncheckedState: [Box]())
  static func add(_ element: AXUIElement, in window: AXUIElement, _ pid: pid_t, length: Int) {
    let box = Box(element: element, window: window, page: element.page, pid: pid, length: length)
    boxes.withLockUnchecked { all in
      all.removeAll { CFEqual($0.element, element) }
      all = all.suffix(19) + [box]
    }
  }
  static func has(_ element: AXUIElement) -> Bool {
    let mine = boxes.withLockUnchecked { $0 }
    guard !mine.isEmpty else { return false }
    if mine.contains(where: { CFEqual($0.element, element) }) { return true }
    // The page may have drawn it anew to show what is in it. Then it is the box on that page with as many letters.
    guard ActionPolicy.fields.contains(element.text("AXRole")), let length = element.length, length > 0 else { return false }
    let gone = mine.filter { $0.length == length && $0.page != nil && $0.element.text("AXRole").isEmpty }
    guard !gone.isEmpty, let page = element.page else { return false }
    return gone.contains { CFEqual($0.page, page) }
  }
  /// One can be read on screen now, in this app or in any.
  static func isShown(in pid: pid_t? = nil) -> Bool {
    let mine = boxes.withLockUnchecked { all in
      all.removeAll { NSRunningApplication(processIdentifier: $0.pid) == nil }
      return all.filter { pid == nil || $0.pid == pid }
    }
    return mine.contains { box in
      if !box.element.text("AXRole").isEmpty { return !box.element.isSecure && box.element.length != 0 }
      // The page drew the box anew, which some do to show what is in it.
      return isShown(box)
    }
  }
  private static func isShown(_ box: Box) -> Bool {
    func shows(_ node: AXUIElement) -> Bool {
      guard !node.isSecure, let length = node.length, length > 0 else { return false }
      return length == box.length || node.protectedField
    }
    let isOpen = box.page?.text("AXRole") == "AXWebArea"
    if isOpen, let all = box.page?.textBoxes { return all.contains(where: shows) }
    var (queue, pos) = ([box.window], 0)
    let end = ProcessInfo.processInfo.systemUptime + 0.6
    while pos < queue.count {
      // Too much to look through. The same page could still show it, and another one doesn't have it.
      if pos >= 6000 || ProcessInfo.processInfo.systemUptime > end {
        if isOpen || box.page == nil { return true }
        break
      }
      let node = queue[pos]
      pos += 1
      if ActionPolicy.fields.contains(node.text("AXRole")), shows(node) { return true }
      queue += node.attr("AXChildren") as? [AXUIElement] ?? []
    }
    boxes.withLockUnchecked { all in all.removeAll { CFEqual($0.element, box.element) } }
    return false
  }
}

@MainActor
extension Session {
  static let noBox = "There is no password box in front. Open the sign-in page first."

  /// Where a password box really is, from the browser or the app and never from the words on the page.
  static func place(of field: AXUIElement, in target: Target) throws -> SavedPassword.Box {
    guard let pages = field.pages else { throw Problem("I couldn’t check where this password box is, so I didn’t type anything.") }
    return SavedPassword.Box(bundle: target.bundle, app: target.name, pages: pages)
  }
  /// The saved ones that belong in this box, for the line about it.
  static func saved(for field: AXUIElement, in target: Target) -> [SavedPassword] {
    guard Access.allows(.passwordBoxes), !target.asks, !target.behind, field.isSecure else { return [] }
    let all = PasswordStore.own.list()
    guard !all.isEmpty, let box = try? place(of: field, in: target) else { return [] }
    return all.filter { $0.fits(box) }
  }
  private static func mayType(in target: Target) throws {
    guard Access.allows(.passwordBoxes) else {
      throw Problem(
        Visitor.isHere ? "Saved passwords are only typed when you ask me yourself."
          : "Typing in password boxes is off. Turn it on in Swoop’s Settings, under Saved passwords.")
    }
    guard !target.asks, !target.behind else { throw Problem("I don’t type saved passwords in macOS’s own windows.") }
  }

  /// “Type my GitHub password”: finds the box and the password that belongs in it. A page that is still loading gets a few seconds.
  func saved(_ name: String, in target: Target, id: UUID) async throws -> Proposal {
    try Self.mayType(in: target)
    let limit = ProcessInfo.processInfo.systemUptime + (pursuit == nil && !completed.isEmpty ? 7 : 1)
    status = "Finding the password box…"
    while true {
      let view = try? await snapshot(target, true)
      try check(id)
      if let view {
        absorb(view)
        let boxes = view.entries.filter { ActionPolicy.fields.contains($0.info.role) && $0.element.isSecure }
        let focus = target.app.element("AXFocusedUIElement")
        if let item = boxes.first(where: { box in focus.map { CFEqual($0, box.element) } == true }) ?? (boxes.count == 1 ? boxes[0] : nil) {
          return try saved(name, in: item, view)
        }
        guard boxes.isEmpty else { throw Problem("There is more than one password box here. Click into the right one first.") }
      }
      guard ProcessInfo.processInfo.systemUptime < limit else {
        // Without one there is nothing to look for, and nothing the brain could do about it.
        if PasswordStore.own.list().isEmpty { throw Problem(SavedPassword.empty) }
        throw Problem(Self.noBox, gap: true)
      }
      try await Task.sleep(for: .milliseconds(300))
      try check(id)
    }
  }
  /// The step for this box. It has the name of the password, and never the password.
  func saved(_ name: String, in item: Found, _ view: ViewState) throws -> Proposal {
    try Self.mayType(in: view.target)
    guard item.element.isSecure else { throw Problem("That box doesn’t hide what is typed in it, so I don’t type a saved password there.") }
    switch SavedPassword.choose(name, from: PasswordStore.own.list(), for: try Self.place(of: item.element, in: view.target)) {
    case .none(let why): throw Problem(why)
    case .found(let saved):
      return Proposal(
        action: .dictate, state: view, title: "Type your " + saved.label, quick: quick, details: "Only for " + saved.place.title, box: item, saved: saved)
    }
  }
  /// Checks everything once more, reads the password from the Keychain and types it. Nothing else gets to see it.
  func fill(_ saved: SavedPassword, in item: Found, _ view: ViewState) async throws -> Outcome {
    let target = view.target, field = item.element
    // Before every few letters, since the page may change while they are typed.
    func stays() throws {
      try Self.mayType(in: target)
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid,
        target.app.element("AXFocusedWindow").map({ CFEqual($0, view.window) }) == true,
        target.app.element("AXFocusedUIElement").map({ CFEqual($0, field) }) == true, field.isSecure
      else { throw Problem("The password box isn’t in front any more, so I stopped.") }
      let place = try Self.place(of: field, in: target)
      guard saved.fits(place) else { throw Problem(saved.refusal(place)) }
    }
    try stays()
    let match: Signature.Match
    let refusal: String
    switch saved.place {
    case .site:
      match = Signature.browser(target)
      refusal = "I couldn’t check that " + target.name + " is the real browser, so I didn’t type your password."
    case .app(_, let name, let signature):
      match = Signature.fits(target.pid, signature)
      refusal = "This isn’t the same " + name + " you saved the password for, so I didn’t type it. If you trust it, replace the password in Swoop’s Settings."
    }
    switch match {
    case .same: break
    case .updated: throw Problem(target.name + " was updated while it was open, so I can’t check that it’s the real one. Quit it, open it again and ask me once more.")
    case .other: throw Problem(refusal)
    }
    lastTyped = nil
    pursuit?.pen = nil
    let password = try PasswordStore.own.password(of: saved)
    Filled.add(field, in: view.window, target.pid, length: password.utf16.count)
    let isWhole = try await Typist(target, field: field, label: "").fill(password, while: stays)
    return Outcome(isWhole ? "Typed your " + saved.label + "." : "The box may not have your whole password. Check it before you sign in.")
  }
}
