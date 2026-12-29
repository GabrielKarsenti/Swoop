import AppKit
import Policy

/// Swoop's small windows: the box, and the answer attached to it. Either one is dragged from
/// anywhere, buttons and empty text included, and they move together. A click is still a click.
final class SwoopPanel: NSPanel {
  /// Where ⌘V goes, from the bar and from the answer under it.
  weak var bar: PillView?
  /// How far the mouse went since the last call. Nil once it lets go.
  var onDrag: ((CGSize?) -> Void)?
  /// Letters at this place in the window can be selected, so the mouse is for them.
  var hasLetters: ((NSPoint) -> Bool)?

  override func sendEvent(_ event: NSEvent) {
    guard event.type == .leftMouseDown, event.clickCount < 2, !event.modifierFlags.contains(.control), onDrag != nil,
      hasLetters?(event.locationInWindow) != true, !(contentView?.hitTest(event.locationInWindow) is NSScroller)
    else { return super.sendEvent(event) }
    let button = contentView?.hitTest(event.locationInWindow) as? NSButton
    // The control under the mouse would keep the mouse to itself, so first see what this becomes.
    guard let release = track(from: Self.place(of: event), on: button) else { return }
    // Since macOS 27 a button ignores a release that was taken out of the queue before.
    if let button {
      if !becomesKeyOnlyIfNeeded { makeKey() }
      return button.performClick(nil)
    }
    NSApp.postEvent(release, atStart: true)
    super.sendEvent(event)
  }
  /// Where the mouse was on the screen. The window moves under it, so a place in the window won't do.
  private static func place(of event: NSEvent) -> NSPoint {
    guard let spot = event.cgEvent?.location, let main = NSScreen.screens.first else { return NSEvent.mouseLocation }
    return NSPoint(x: spot.x, y: main.frame.maxY - spot.y)
  }
  /// Follows the mouse until it lets go. Gives back that event when it hardly moved: a click.
  private func track(from start: NSPoint, on button: NSButton?) -> NSEvent? {
    var last = start
    var moving = false
    // A hand slips a little on a small button, and it still means the button.
    let slip = button == nil ? 3.0 : 10
    button?.highlight(true)
    defer {
      button?.highlight(false)
      if moving { onDrag?(nil) }
    }
    while true {
      let next = nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.5), inMode: .eventTracking, dequeue: true)
      guard let next else {
        // The release can get lost, for example when another space comes up.
        if NSEvent.pressedMouseButtons & 1 == 0 { return nil }
        continue
      }
      if next.type == .leftMouseUp { return moving ? nil : next }
      let now = Self.place(of: next)
      guard moving || hypot(now.x - start.x, now.y - start.y) > slip else { continue }
      if !moving { button?.highlight(false) }
      moving = true
      onDrag?(CGSize(width: now.x - last.x, height: now.y - last.y))
      last = now
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      event.charactersIgnoringModifiers == "v", let bar
    {
      bar.paste()
      return true
    }
    if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
      let editor = firstResponder as? NSTextView
    {
      switch event.charactersIgnoringModifiers {
      case "v": editor.pasteAsPlainText(nil)
      case "c": editor.copy(nil)
      case "x": editor.cut(nil)
      case "a": editor.selectAll(nil)
      case "z": editor.undoManager?.undo()
      default: return super.performKeyEquivalent(with: event)
      }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }
  // A click on the wave leaves the keyboard with the app the words are for.
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

extension NSTextView {
  /// There are letters here, not only the empty part of a line.
  func hasLetters(at place: NSPoint) -> Bool {
    let spot = convert(place, from: nil)
    guard visibleRect.contains(spot), let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return false }
    let point = NSPoint(x: spot.x - textContainerOrigin.x, y: spot.y - textContainerOrigin.y)
    let glyph = layoutManager.glyphIndex(for: point, in: textContainer)
    return layoutManager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).insetBy(dx: -2, dy: 0).contains(point)
  }
}

@MainActor
extension AppDelegate {
  /// The mouse has hold of the box or its answer.
  func drag(_ way: CGSize?) {
    guard let way else { return drop() }
    // macOS rounds where a window is. Without the exact place it would fall behind the mouse.
    var spot = held ?? panel.frame.origin
    spot.x += way.width
    spot.y += way.height
    held = spot
    let frame = NSRect(origin: spot, size: panel.frame.size)
    panel.setFrameOrigin(spot)
    if let area = area(under: frame)?.visibleFrame { home = PillLayout.home(dragged: frame, in: area) }
    answerBox.follow()
  }
  /// It stays where it was let go, all of it on the screen, and opens there from now on.
  private func drop() {
    held = nil
    guard let screen = area(under: panel.frame) else { return }
    let area = screen.visibleFrame
    home = PillLayout.home(PillLayout.spot(home: home, in: area), in: area)
    spot = PillLayout.spot(home: home, in: area, screen: screen.name)
    let end = PillLayout.frame(pill.wanted, home: home, in: area)
    guard end != panel.frame, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      panel.setFrame(end, display: true)
      return answerBox.place()
    }
    gliding = true
    NSAnimationContext.runAnimationGroup {
      $0.duration = 0.16
      $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().setFrame(end, display: true)
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        self?.gliding = false
        self?.fit()
        self?.answerBox.place()
      }
    }
  }
  /// The screen that has the middle of the box, or the nearest one.
  private func area(under frame: NSRect) -> NSScreen? {
    let middle = NSPoint(x: frame.midX, y: frame.midY)
    return NSScreen.screens.first { $0.frame.contains(middle) } ?? panel.screen ?? NSScreen.main
  }
}
