import AppKit
import Policy
import os

/// One finger, pencil or pair of fingers that moves on the phone's picture of this Mac, from when it
/// comes down until it lifts. Only `PhoneLink` uses it, under the same rules as a press.
@MainActor
final class MovingFinger {
  private enum Work {
    case none
    case scroll(Scrolling, at: CGPoint)
    /// The mouse button is down. `off` is how far it is from the finger, when the finger was only near an edge.
    case hold(at: CGPoint, off: CGVector, bar: AXUIElement?)
  }
  private var work = Work.none
  private var flags: CGEventFlags = []
  private var coasting: Task<Void, Never>?
  /// Points a second, while a page glides on.
  private var pace = 0.0
  private var watch: Task<Void, Never>?
  private var heard = 0.0
  private var turn = 0

  /// True when it took hold of something, so the phone knows it isn't scrolling.
  func take(_ finger: Finger, on display: CGRect) async -> Bool {
    guard let point = finger.point(on: display) else {
      drop()
      return false
    }
    heard = ProcessInfo.processInfo.systemUptime
    switch finger.phase {
    case .down:
      drop()
      still()
      guard display.contains(point) else { return false }
      flags = Mouse.flags(finger.keys)
      return await begin(finger, point, display)
    case .move: move(to: point, display)
    case .up: await lift(finger.speed(on: display), point, display)
    case .cancel: drop()
    }
    return false
  }
  private func begin(_ finger: Finger, _ point: CGPoint, _ display: CGRect) async -> Bool {
    turn += 1
    let mine = turn
    var hold = Spot.Hold.scroll
    var window: AXUIElement?
    switch finger.way {
    case .carry: hold = .grab(point)
    case .roll: break
    case .slide:
      let found = await Touched.at(point)
      hold = found.spot.hold(at: point, reach: finger.reach(on: display), on: display)
      window = found.window
    }
    guard mine == turn else { return false }
    // A scroll goes to whatever is under the pointer.
    switch hold {
    case .scroll:
      Mouse.send(.mouseMoved, point, flags: flags)
      Mouse.scroll(0, 0, at: point, phase: .began, flags: flags)
      work = .scroll(Scrolling(from: point), at: point)
    case .grab(let start), .window(let start):
      Mouse.send(.mouseMoved, start, flags: flags)
      try? await Task.sleep(for: .milliseconds(25))
      guard mine == turn else { return false }
      Mouse.send(.leftMouseDown, start, flags: flags, count: 1)
      if case .grab = hold { window = nil }
      work = .hold(at: start, off: CGVector(dx: start.x - point.x, dy: start.y - point.y), bar: window)
      guardButton()
      // macOS measures a change of size from the first drag, not from the press, and a fast finger's
      // first one is far away. Less than two points doesn't count, and neither does one that is
      // followed at once, because macOS makes one of the two.
      Mouse.send(.leftMouseDragged, CGPoint(x: start.x + 2, y: start.y + 2), flags: flags, count: 1, from: start)
      try? await Task.sleep(for: .milliseconds(20))
    }
    #if LAB
      Lab.note("finger \(finger.way.rawValue) \(hold)")
    #endif
    if case .scroll = hold { return false }
    return true
  }
  private func move(to point: CGPoint, _ display: CGRect) {
    switch work {
    case .none: break
    case .scroll(var scroll, let at):
      let way = scroll.move(to: point)
      work = .scroll(scroll, at: at)
      if way != (0, 0) { Mouse.scroll(way.x, way.y, at: at, phase: .changed, flags: flags) }
    case .hold(let last, let off, let bar):
      let next = CGPoint(
        x: min(max(point.x + off.dx, display.minX), display.maxX - 1), y: min(max(point.y + off.dy, display.minY), display.maxY - 1))
      guard next != last else { return }
      Mouse.send(.leftMouseDragged, next, flags: flags, count: 1, from: last)
      work = .hold(at: next, off: off, bar: bar)
    }
  }
  private func lift(_ speed: CGVector, _ point: CGPoint, _ display: CGRect) async {
    move(to: point, display)
    let done = work
    work = .none
    watch?.cancel()
    switch done {
    case .none: break
    case .scroll(let scroll, let at):
      Mouse.scroll(0, 0, at: at, phase: .ended, flags: flags)
      if let coast = scroll.coast(speed) { glide(coast, at: at) }
    case .hold(let at, _, let bar):
      Mouse.send(.leftMouseUp, at, flags: flags, count: 1)
      // At the end of the display, macOS already fills that side by itself.
      if let bar, let side = Spot.flick(speed), at.x > display.minX + 3, at.x < display.maxX - 4 {
        try? await Task.sleep(for: .milliseconds(80))
        Desktop.fill(side, bar)
      }
    }
    #if LAB
      Lab.note("finger up \(Int(speed.dx)) \(Int(speed.dy))")
    #endif
  }
  private func glide(_ coast: Coast, at point: CGPoint) {
    let flags = flags
    coasting = Task { [weak self] in
      var coast = coast
      var last = ProcessInfo.processInfo.systemUptime
      var phase = Mouse.Momentum.began
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(8))
        let now = ProcessInfo.processInfo.systemUptime
        // The page belongs to a finger again.
        guard !Task.isCancelled, let way = coast.step(now - last) else { break }
        self?.pace = hypot(Double(way.x), Double(way.y)) / max(now - last, 0.001)
        last = now
        guard way != (0, 0) else { continue }
        Mouse.scroll(way.x, way.y, at: point, momentum: phase, flags: flags)
        phase = .changed
      }
      if phase == .changed { Mouse.scroll(0, 0, at: point, momentum: .ended, flags: flags) }
      self?.pace = 0
    }
  }
  /// Stops a page that glides on. True when it was still going fast, so a tap was meant to stop it.
  @discardableResult
  func still() -> Bool {
    coasting?.cancel()
    coasting = nil
    defer { pace = 0 }
    return pace > 250
  }
  /// Lets go of everything where it is. A mouse button must never stay down because a phone went away.
  func drop() {
    turn += 1
    watch?.cancel()
    switch work {
    case .none: return
    case .scroll(_, let at): Mouse.scroll(0, 0, at: at, phase: .ended, flags: flags)
    case .hold(let at, _, _): Mouse.send(.leftMouseUp, at, flags: flags, count: 1)
    }
    work = .none
  }
  /// The phone says twice a second that the finger is still there.
  private func guardButton() {
    watch = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, let self else { return }
        if ProcessInfo.processInfo.systemUptime - self.heard > 2.5 { return self.drop() }
      }
    }
  }
}

/// What is on this Mac where a finger came down.
private struct Touched: @unchecked Sendable {
  var spot = Spot()
  var window: AXUIElement?

  /// An app that is busy doesn't answer, and then the finger just scrolls.
  static func at(_ point: CGPoint) async -> Touched {
    let bars = await MainActor.run { NSScroller.preferredScrollerStyle == .legacy }
    return await withCheckedContinuation { continuation in
      let waiting = OSAllocatedUnfairLock<CheckedContinuation<Touched, Never>?>(initialState: continuation)
      let answer: @Sendable (Touched) -> Void = { found in
        let held = waiting.withLock { held in
          defer { held = nil }
          return held
        }
        held?.resume(returning: found)
      }
      DispatchQueue.global(qos: .userInteractive).async { answer(look(point, bars)) }
      DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + 0.25) { answer(Touched()) }
    }
  }
  private static func look(_ point: CGPoint, _ bars: Bool) -> Touched {
    var found = Touched()
    found.spot.showsBars = bars
    guard let hit = AXUIElementCreateSystemWide().element(at: point) else { return found }
    var part: AXUIElement? = hit
    for _ in 0..<4 {
      guard let here = part else { break }
      let role = here.text("AXRole")
      found.spot.roles.append(role)
      if role == "AXWindow" { break }
      part = here.element("AXParent")
    }
    if let window = beside(point) ?? (found.spot.roles.first == "AXWindow" ? hit : hit.element("AXWindow")) {
      found.window = window
      found.spot.window = window.bounds
      found.spot.closeButton = window.element("AXCloseButton")?.bounds
      found.spot.isFullScreen = window.attr("AXFullScreen") as? Bool == true
      found.spot.canResize = window.settable("AXSize")
    }
    return found
  }
  /// A window whose edge is just next to the finger, in front of the one under it.
  private static func beside(_ point: CGPoint) -> AXUIElement? {
    let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in all {
      guard let frame = (window[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
        let layer = window[kCGWindowLayer as String] as? Int, let pid = window[kCGWindowOwnerPID as String] as? pid_t
      else { continue }
      if frame.contains(point) {
        if layer == 0 { return nil }
        continue
      }
      guard layer == 0, frame.width > 120, frame.height > 80, frame.insetBy(dx: -14, dy: -14).contains(point) else { continue }
      let windows = AXUIElementCreateApplication(pid).attr("AXWindows") as? [AXUIElement] ?? []
      if let match = windows.first(where: { $0.bounds.map { abs($0.minX - frame.minX) < 2 && abs($0.minY - frame.minY) < 2 && abs($0.width - frame.width) < 2 } == true }) {
        return match
      }
    }
    return nil
  }
}

/// The mouse, for the person on the phone and for Swoop itself.
enum Mouse {
  enum Phase: Int64 { case none = 0, began = 1, changed = 2, ended = 4 }
  enum Momentum: Int64 { case none = 0, began = 1, changed = 2, ended = 3 }
  private static var source: CGEventSource? { CGEventSource(stateID: .hidSystemState) }

  static func send(_ kind: CGEventType, _ point: CGPoint, flags: CGEventFlags = [], count: Int = 0, from last: CGPoint? = nil) {
    let button: CGMouseButton
    switch kind {
    case .rightMouseDown, .rightMouseUp, .rightMouseDragged: button = .right
    case .otherMouseDown, .otherMouseUp, .otherMouseDragged: button = .center
    default: button = .left
    }
    guard let event = CGEvent(mouseEventSource: source, mouseType: kind, mouseCursorPosition: point, mouseButton: button) else { return }
    if count > 0 { event.setIntegerValueField(.mouseEventClickState, value: Int64(count)) }
    if let last {
      event.setIntegerValueField(.mouseEventDeltaX, value: Int64((point.x - last.x).rounded()))
      event.setIntegerValueField(.mouseEventDeltaY, value: Int64((point.y - last.y).rounded()))
    }
    event.flags = flags
    post(event, "mouse \(kind.rawValue) \(Int(point.x)),\(Int(point.y)) \(count) \(flags.rawValue & 0x1e0000)")
  }
  private static func post(_ event: CGEvent, _ line: @autoclosure () -> String) {
    #if LAB
      // Someone is at the Mac, so the test only writes down what it would do.
      if CommandLine.arguments.contains("--dry") { return Lab.note(line()) }
    #endif
    event.post(tap: .cghidEventTap)
  }
  /// With the phases of a trackpad, so pages bounce at the end and go back with a swipe.
  static func scroll(_ x: Int, _ y: Int, at point: CGPoint, phase: Phase = .none, momentum: Momentum = .none, flags: CGEventFlags = []) {
    guard
      let event = CGEvent(
        scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(clamping: y), wheel2: Int32(clamping: x), wheel3: 0)
    else { return }
    event.location = point
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase.rawValue)
    event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum.rawValue)
    event.flags = flags
    post(event, "scroll \(x) \(y) phase \(phase.rawValue) momentum \(momentum.rawValue)")
  }
  static func flags(_ keys: [HeldKey]?) -> CGEventFlags {
    (keys ?? []).reduce(into: []) { flags, key in
      switch key {
      case .command: flags.insert(.maskCommand)
      case .option: flags.insert(.maskAlternate)
      case .control: flags.insert(.maskControl)
      case .shift: flags.insert(.maskShift)
      }
    }
  }
}
