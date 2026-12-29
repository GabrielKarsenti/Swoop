import AppKit
import Policy

/// The password card on the phone, seen from the Mac. It knows which box it is for and never holds
/// the password: what is said goes to the phone piece by piece, and what comes back is typed once.
@MainActor
final class PasswordCard {
  let id = UUID()
  let guest: UUID
  var view: ViewState?
  var item: Found?
  var place = ""
  /// Said while the box was still being looked for.
  var early = [PasswordEdit]()
  var isTyping = false
  /// It is for the Mac's lock screen.
  var unlocks = false
  var isReady: Bool { item != nil || unlocks }
  var work: Task<Void, Never>?
  var lapse: Task<Void, Never>?
  init(_ guest: UUID) { self.guest = guest }
}

/// While a card is open, the words of the call go nowhere else: not to the bar, the history, Claude
/// or the other devices. Swoop doesn't repeat them out loud and never presses Return after them.
@MainActor
extension PhoneLink {
  /// `quietly` for a card nobody asked for, which just doesn't open without a box.
  func askPassword(_ guest: Guest, _ said: [PasswordEdit] = [], quietly: Bool = false) {
    if let card { close(card, "") }
    let card = PasswordCard(guest.id)
    card.early = said
    self.card = card
    renew(card)
    wake()
    card.work = Task {
      do {
        let box = try await find(card)
        guard self.card === card else { return }
        guest.send(.passwordBox(box))
        guest.send(.passwordSaid(card.id, card.early))
        if card.early.isEmpty, !quietly, guest.id == caller?.id, guest.aloud { speak("Say your password for " + box.place) }
        card.early = []
      } catch {
        guard self.card === card else { return }
        close(card, quietly ? "" : error.localizedDescription)
        if !quietly, guest.id == caller?.id, guest.aloud { speak(error.localizedDescription) }
      }
    }
  }
  /// Everything said while the card is open.
  func spell(_ text: String, _ card: PasswordCard) {
    let edits = SpokenPassword.read(text)
    guard !edits.contains(.cancel) else { return close(card, "") }
    renew(card)
    if !card.isReady { card.early += edits } else { guests[card.guest]?.send(.passwordSaid(card.id, edits)) }
  }
  func fill(_ id: UUID, _ text: String, _ guest: Guest) {
    guard let card, card.id == id, card.guest == guest.id, card.isReady else {
      return guest.send(.passwordOver(id, "That took too long, so nothing was typed. Try again."))
    }
    guard !card.isTyping else { return }
    card.isTyping = true
    Task {
      do {
        var note = ""
        if card.unlocks { try await unlock(text) } else { note = try await type(text, card) }
        close(card, note)
        if guest.id == caller?.id, guest.aloud { speak(card.unlocks ? "Your Mac is unlocked." : note.isEmpty ? "It’s typed in." : note) }
        // Claude was waiting for it. It learns that it is there and not what it is.
        if !card.unlocks, let question = session.pursuit?.question, ActionPolicy.secret(question) {
          session.enter("I filled in the password box myself. Go on.")
        }
      } catch {
        close(card, error.localizedDescription)
        if guest.id == caller?.id, guest.aloud { speak(error.localizedDescription) }
      }
    }
  }
  func close(_ card: PasswordCard, _ why: String) {
    card.work?.cancel()
    card.lapse?.cancel()
    guard self.card === card else { return }
    self.card = nil
    guests[card.guest]?.send(.passwordOver(card.id, why))
  }
  private func renew(_ card: PasswordCard) {
    card.lapse?.cancel()
    card.lapse = Task { [weak self] in
      try? await Task.sleep(for: .seconds(180))
      if !Task.isCancelled, !card.isTyping { self?.close(card, "The password card closed because nothing happened for a while.") }
    }
  }

  // MARK: The box

  private func find(_ card: PasswordCard) async throws -> PasswordBox {
    if AppDelegate.locked { return try await unlockBox(card) }
    try mayType()
    guard let front = Target(NSWorkspace.shared.frontmostApplication) ?? session.target else { throw Problem(Self.none) }
    guard front.eligible else {
      throw Problem(
        front.asks ? "That’s macOS asking. Turn on “Answer macOS’s own pop-ups” under Access in Swoop on your Mac first."
          : "Swoop can’t type passwords in " + front.name + ". Use the hand button to press there yourself.")
    }
    let view = try await Task.detached(priority: .userInitiated) { try ViewState(front, scan: true, budget: 3) }.value
    let boxes = view.entries.filter { ActionPolicy.fields.contains($0.info.role) && $0.element.protectedField }
    // One that hides what is typed counts more than one that is only named like it.
    let real = boxes.filter { ($0.element.text("AXRole") + $0.element.text("AXSubrole")).lowercased().contains("secure") }
    let focus = front.app.element("AXFocusedUIElement")
    let pool = real.isEmpty ? boxes : real
    guard !pool.isEmpty else { throw Problem(Self.none) }
    guard let item = boxes.first(where: { box in focus.map { CFEqual($0, box.element) } == true }) ?? (pool.count == 1 ? pool[0] : nil) else {
      throw Problem("There is more than one password box there. Press the right one with the hand button, then try again.")
    }
    let (place, isSafe) = Self.site(of: item.element, in: front)
    (card.view, card.item, card.place) = (view, item, place)
    return PasswordBox(id: card.id, place: place, isSafe: isSafe)
  }
  private static let none = "There is no password box in front on your Mac. Open the sign-in page first."
  private func mayType() throws {
    if let visit = session.visit { throw Problem("Your Mac is working on something for " + visit.name + ". Stop that first, or try again when it is done.") }
    guard Access.allows(.passwordBoxes) else { throw Problem("Typing in password boxes is off. Turn it on under Access in Swoop on your Mac.") }
    guard !AppDelegate.locked else { throw Problem("Your Mac is locked. Unlock it first.") }
    guard AXIsProcessTrusted() else { throw Problem("Turn on Accessibility for Swoop on your Mac, in its Settings.") }
  }
  /// The real address of the page the box is on. A page could write any name in its text.
  private static func site(of field: AXUIElement, in target: Target) -> (place: String, isSafe: Bool) {
    var pages = [URL]()
    var node = field.element("AXParent")
    for _ in 0..<200 {
      guard let el = node else { break }
      if el.text("AXRole") == "AXWebArea", let url = el.attr("AXURL") as? URL { pages.append(url) }
      node = el.element("AXParent")
    }
    func name(_ url: URL) -> String { (url.host() ?? url.scheme ?? "").replacing(#/^www\./#, with: "") }
    guard let inner = pages.first, let outer = pages.last else { return (target.name, true) }
    let isSafe = pages.allSatisfy { $0.scheme != "http" || ["localhost", "127.0.0.1", "::1"].contains($0.host()) }
    // A box in a frame belongs to someone else than the page around it.
    return (name(inner) == name(outer) ? name(outer) : name(inner) + " inside " + name(outer), isSafe)
  }
  /// Types it if everything is still as it was when the card opened. Returns what to check, if anything.
  private func type(_ text: String, _ card: PasswordCard) async throws -> String {
    try mayType()
    guard let view = card.view, let item = card.item, (1...PasswordDraft.limit).contains(text.count), ActionPolicy.clean(text) else {
      throw Problem("That password has characters Swoop can’t type.")
    }
    let target = view.target
    func isSame() -> Bool {
      NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid
        && target.app.element("AXFocusedWindow").map { CFEqual($0, view.window) } == true
        && item.element.protectedField && Self.site(of: item.element, in: target).place == card.place
    }
    guard isSame() else { throw Problem("Your Mac shows something else now, so nothing was typed. Try again.") }
    try await Desktop.focus(item, in: view)
    guard isSame(), let field = target.app.element("AXFocusedUIElement"), field.protectedField else {
      throw Problem("The password box isn’t ready any more, so nothing was typed. Try again.")
    }
    let isWhole = try await Typist(target, field: field, label: "").fill(text)
    return isWhole ? "" : "The box may not have the whole password. Check it before you sign in."
  }
}
