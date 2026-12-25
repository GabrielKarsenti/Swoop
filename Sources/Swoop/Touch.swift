import AppKit
import Policy

/// Presses the Mac's screen for the person who is looking at it on their iPhone or iPad.
///
/// It is the person's own finger, so it goes anywhere their mouse would, macOS's pop-ups included.
/// That is also why nothing else may call it: Swoop's own clicks and Claude's stay in `Desktop`, with
/// its rules, and never answer such a pop-up. Only `PhoneLink` gets here, with a packet from a paired
/// device that is looking at this display right now.
@MainActor
extension PhoneLink {
  func press(_ press: Press, _ guest: Guest) {
    guard presses else { return guest.send(.unpressed("Pressing is off on your Mac. Turn it on in Swoop’s settings there.")) }
    guard let display = guest.cast?.display, let point = press.point(on: CGDisplayBounds(display)) else { return }
    guard !AppDelegate.locked else { return guest.send(.unpressed("Your Mac is locked. Unlock it first.")) }
    guard AXIsProcessTrusted() else { return guest.send(.unpressed("Turn on Accessibility for Swoop on your Mac, in its Settings.")) }
    let count = press.isSecondary ? 1 : guest.presses.add(point, at: ProcessInfo.processInfo.systemUptime, within: NSEvent.doubleClickInterval + 0.15)
    wake()
    let before = guest.pressing
    guest.pressing = Task {
      await before?.value
      await Self.click(point, count: count, secondary: press.isSecondary)
    }
  }
  /// Like a mouse: it gets there, goes down and comes up. Some pop-ups ignore a click without the rest.
  private static func click(_ point: CGPoint, count: Int, secondary: Bool) async {
    let source = CGEventSource(stateID: .hidSystemState)
    let button = secondary ? CGMouseButton.right : .left
    func send(_ kind: CGEventType) {
      guard let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: button) else { return }
      if kind != .mouseMoved { event.setIntegerValueField(.mouseEventClickState, value: Int64(count)) }
      event.post(tap: .cghidEventTap)
    }
    send(.mouseMoved)
    try? await Task.sleep(for: .milliseconds(40))
    send(secondary ? .rightMouseDown : .leftMouseDown)
    try? await Task.sleep(for: .milliseconds(60))
    send(secondary ? .rightMouseUp : .leftMouseUp)
  }
}
