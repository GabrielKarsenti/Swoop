import AppKit
import Policy

/// A mouse step with every place in it found.
struct Grip {
  /// One place the pointer goes to.
  struct Stop {
    var point: CGPoint
    /// What is there, in the app's own words when it has any.
    let label: String
    let target: Target
    /// The control or item itself, for one from the list. It can have moved since.
    var element: AXUIElement? = nil
    var rect: CGRect? = nil
    /// It can be pressed or slid, so its name says what happens.
    var isControl = false
  }
  let step: MouseStep
  let stops: [Stop]
  var names: [String] { stops.map(\.label) }
  /// The names that decide whether this is fine: what is clicked, or where a drag ends and the control it began on.
  var weighty: [String] {
    guard step.kind.acts else { return [] }
    guard step.kind == .drag else { return names }
    return stops.dropFirst().map(\.label) + (stops.first.map { $0.isControl ? [$0.label] : [] } ?? [])
  }
  /// All of it happens in another app than the one in front.
  func isElsewhere(than target: Target) -> Bool { stops.allSatisfy { $0.target.pid != target.pid } }
  /// “ in Google Chrome” when it ends in another app, so a drop in the wrong window is noticed.
  func away(from target: Target) -> String {
    stops.last.flatMap { $0.target.pid == target.pid ? nil : " in " + $0.target.name } ?? ""
  }
}

extension Desktop {
  /// The button that is down right now, and where to let go of it. A button that stays down leaves the Mac unusable.
  private static var held: (up: CGEventType, home: CGPoint)?
  static var isHolding: Bool { held != nil }
  /// Whether the person has taken the mouse since that moment. The session says so.
  static var tookOver: (_ since: TimeInterval) -> Bool = { _ in false }

  /// Lets go of whatever is held, back where it began, so nothing is dropped halfway.
  static func letGo() {
    guard let held else { return }
    if held.up == .leftMouseUp { Mouse.send(.leftMouseDragged, held.home) }
    Mouse.send(held.up, held.home, count: 1)
    self.held = nil
  }

  /// A mouse step, from checking every place again to letting go of the button.
  static func use(_ grip: Grip, _ state: ViewState, amount: Int = 1) async throws -> Outcome {
    let (step, target) = (grip.step, state.target)
    let away = grip.away(from: target)
    let done = step.words(grip.names, .done) + (away.isEmpty ? " in " + target.name : away) + "."
    if case .wheel(let across, let down) = step.kind {
      let place = try grip.stops.first.map { try settled($0, step, state) }
      let sideways = across != 0
      let turn = sideways ? across : down
      try await Scroller.scroll(
        turn > 0 ? 1 : -1, screens: abs(turn), sideways: sideways, at: place, flags: Mouse.flags(step.keys), in: state)
      return Outcome(done)
    }
    let points = try grip.stops.map { try settled($0, step, state) }
    guard let first = points.first else { throw Problem("That step has no place in it.") }
    clear()
    let pointer = CGEvent(source: nil)?.location
    let flags = Mouse.flags(step.keys)
    switch step.kind {
    case .hover:
      // The pointer stays, since what it shows goes away with it.
      Mouse.send(.mouseMoved, CGPoint(x: first.x + 3, y: first.y + 2), flags: flags)
      try await rest(30, since: nil)
      Mouse.send(.mouseMoved, first, flags: flags)
      try await rest(450, since: nil)
      return Outcome(done)
    case .right:
      try await press(at: first, .right, flags: flags)
      try await rest(250, since: nil)
      return Outcome(done)
    case .drag:
      try await drag(points, flags: flags, hold: step.seconds ?? 0.3)
    case .hold:
      try await press(at: first, flags: flags, hold: step.seconds ?? 1)
    case .double: try await press(at: first, times: 2, flags: flags)
    case .triple: try await press(at: first, times: 3, flags: flags)
    case .middle: try await press(at: first, .center, flags: flags)
    case .click, .wheel: try await press(at: first, flags: flags)
    }
    try? await Task.sleep(for: .milliseconds(60))
    if let pointer { CGWarpMouseCursorPosition(pointer) }
    // A click on another app's window brings it to the front.
    if grip.stops.contains(where: { $0.target.pid != target.pid }) {
      try? await Task.sleep(for: .milliseconds(200))
      if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, front != target.pid, front != getpid() {
        return Outcome(done, pid: front)
      }
    }
    return Outcome(done)
  }

  /// Presses a mouse button once or more, and holds it as long as asked.
  static func press(
    at point: CGPoint, _ button: CGMouseButton = .left, times: Int = 1, flags: CGEventFlags = [], hold: Double = 0.06
  ) async throws {
    let (down, up): (CGEventType, CGEventType) =
      button == .right ? (.rightMouseDown, .rightMouseUp) : button == .center ? (.otherMouseDown, .otherMouseUp) : (.leftMouseDown, .leftMouseUp)
    // Many buttons only notice a click after the pointer has come in.
    Mouse.send(.mouseMoved, point, flags: flags)
    try await Task.sleep(for: .milliseconds(40))
    let began = ProcessInfo.processInfo.systemUptime
    defer { letGo() }
    for count in 1...max(times, 1) {
      held = (up, point)
      Mouse.send(down, point, flags: flags, count: count)
      try await rest(Int(hold * 1000), since: hold > 0.2 ? began : nil)
      Mouse.send(up, point, flags: flags, count: count)
      held = nil
      if count < times { try await Task.sleep(for: .milliseconds(50)) }
    }
  }

  /// Picks something up, carries it past every point and lets go at the last.
  private static func drag(_ points: [CGPoint], flags: CGEventFlags, hold: Double) async throws {
    guard let start = points.first, let end = points.last, points.count > 1 else { return }
    Mouse.send(.mouseMoved, start, flags: flags)
    try await Task.sleep(for: .milliseconds(60))
    let began = ProcessInfo.processInfo.systemUptime
    // Stopped, failed or interrupted, it goes back to where it was picked up.
    defer { letGo() }
    held = (.leftMouseUp, start)
    Mouse.send(.leftMouseDown, start, flags: flags, count: 1)
    try await rest(Int(hold * 1000), since: began)
    var last = start
    func move(_ point: CGPoint) {
      Mouse.send(.leftMouseDragged, point, flags: flags, count: 1, from: last)
      last = point
    }
    // A few small moves first. Apps wait for those before they pick anything up, and a page needs a moment more.
    let way = CGPoint(x: points[1].x - start.x, y: points[1].y - start.y)
    let length = max(hypot(way.x, way.y), 1)
    for distance in [2.0, 5, 8] where distance < length {
      move(CGPoint(x: start.x + way.x / length * distance, y: start.y + way.y / length * distance))
      try await rest(20, since: began)
    }
    try await rest(100, since: began)
    for (n, goal) in points.enumerated().dropFirst() {
      for point in DragPath.points(from: last, to: goal) {
        move(point)
        try await rest(9, since: began)
      }
      // A folder opens under what is held over it, and a target lights up. Tiny moves keep the drag alive.
      let wait = n == points.count - 1 ? 8 : 24
      for beat in 0..<wait {
        move(CGPoint(x: goal.x + (beat % 2 == 0 ? 1 : 0), y: goal.y))
        try await rest(45, since: began)
      }
    }
    move(end)
    try await rest(40, since: began)
    Mouse.send(.leftMouseUp, end, flags: flags, count: 1)
    held = nil
  }
  /// `since` is when the button went down, for a step long enough that the person can want the mouse back.
  private static func rest(_ milliseconds: Int, since: TimeInterval?) async throws {
    let end = ProcessInfo.processInfo.systemUptime + Double(milliseconds) / 1000
    repeat {
      let left = end - ProcessInfo.processInfo.systemUptime
      try await Task.sleep(for: .seconds(max(min(left, 0.1), 0)))
      if let since, tookOver(since) { throw Problem("The user took the mouse, so I let go before it was done.") }
    } while ProcessInfo.processInfo.systemUptime < end - 0.002
  }

  /// Where a stop is now, after making sure that what is there is still what was asked for.
  private static func settled(_ stop: Grip.Stop, _ step: MouseStep, _ state: ViewState) throws -> CGPoint {
    let isFront = stop.target.pid == state.target.pid
    guard stop.target.eligible, isFront || !stop.target.asks else { throw Problem("I can’t use the mouse in " + stop.target.name + ".") }
    if isFront, state.window.bounds != state.frame { throw Problem("The window moved. Look again.") }
    var point = stop.point
    if let element = stop.element, let old = stop.rect {
      guard let now = element.bounds else { throw Problem("“" + stop.label + "” isn’t there anymore. Look again.") }
      // It can have slid a little, as lists do. The pointer goes along.
      point = CGPoint(x: point.x + now.minX - old.minX, y: point.y + now.minY - old.minY)
      guard now.insetBy(dx: -1, dy: -1).contains(point) else { throw Problem("“" + stop.label + "” changed. Look again.") }
    }
    guard let top = AXUIElementCreateSystemWide().element(at: point), top.isPart(of: stop.target) else {
      throw Problem("Something is covering “" + stop.label + "”.")
    }
    switch step.kind {
    case .hover, .wheel: return point
    default: break
    }
    guard !top.offHands else { throw Problem("That’s a password box. You have to fill it in yourself.") }
    if step.kind.acts, let real = control(at: point, in: stop.target), !real.label.isEmpty,
      ActionPolicy.care(label: real.label).rawValue > ActionPolicy.care(label: stop.label).rawValue
    {
      throw Problem("That spot is “" + real.label + "”, so I left it alone.")
    }
    return point
  }

  /// The app whose window is on top at a point.
  static func owner(at point: CGPoint) -> Target? {
    guard let element = AXUIElementCreateSystemWide().element(at: point) else { return nil }
    let ids = [element.element("AXWindow")?.process, element.process].compactMap { $0 }
    return ids.lazy.compactMap { Target(NSRunningApplication(processIdentifier: $0)) }.first
  }
}

/// How a slider is laid out, so it can be dragged to a share of its way.
struct Track {
  let knob: CGPoint
  private let rect: CGRect
  private let size: CGSize
  init?(_ slider: AXUIElement) {
    guard slider.text("AXRole") == "AXSlider", let rect = slider.bounds else { return nil }
    self.rect = rect
    let part = (slider.attr("AXChildren") as? [AXUIElement])?.first { $0.text("AXRole") == "AXValueIndicator" }?.bounds
    let side = min(rect.width, rect.height)
    size = part?.size ?? CGSize(width: min(side, 20), height: min(side, 20))
    func number(_ key: String) -> Double? { (slider.attr(key) as? NSNumber)?.doubleValue }
    let (low, high) = (number("AXMinValue") ?? 0, number("AXMaxValue") ?? 1)
    let share = number("AXValue").map { high > low ? ($0 - low) / (high - low) : 0 } ?? 0
    knob = part.map { CGPoint(x: $0.midX, y: $0.midY) } ?? Self.point(share, rect, size)
  }
  func point(at percent: Double) -> CGPoint { Self.point(percent / 100, rect, size) }
  private static func point(_ share: Double, _ rect: CGRect, _ size: CGSize) -> CGPoint {
    let share = min(max(share, 0), 1)
    return rect.width >= rect.height
      ? CGPoint(x: rect.minX + size.width / 2 + (rect.width - size.width) * share, y: rect.midY)
      // Up is more.
      : CGPoint(x: rect.midX, y: rect.maxY - size.height / 2 - (rect.height - size.height) * share)
  }
}
