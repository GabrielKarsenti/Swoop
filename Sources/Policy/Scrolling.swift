import Foundation

/// Turns the way of a finger into whole points to scroll, so the page stays under it.
public struct Scrolling: Sendable {
  private enum Path { case across, down, free }
  private var last: CGPoint
  private var path: Path?
  private var rest = CGVector.zero
  public init(from start: CGPoint) { last = start }

  /// Nobody moves a finger perfectly straight, so a scroll that starts clearly up or across stays that way.
  public mutating func move(to point: CGPoint) -> (x: Int, y: Int) {
    let way = CGVector(dx: point.x - last.x, dy: point.y - last.y)
    guard way != .zero else { return (0, 0) }
    last = point
    if path == nil {
      let (across, down) = (abs(way.dx), abs(way.dy))
      path = across > down * 1.7 ? .across : down > across * 1.7 ? .down : .free
    }
    return whole(kept(way))
  }
  /// What the page still does after the finger let go. Nil when it was too slow for that.
  public func coast(_ speed: CGVector) -> Coast? {
    let speed = kept(speed)
    return hypot(speed.dx, speed.dy) < Coast.least * 3 ? nil : Coast(speed)
  }
  private func kept(_ way: CGVector) -> CGVector {
    CGVector(dx: path == .down ? 0 : way.dx, dy: path == .across ? 0 : way.dy)
  }
  private mutating func whole(_ way: CGVector) -> (x: Int, y: Int) { Self.whole(way, &rest) }
  static func whole(_ way: CGVector, _ rest: inout CGVector) -> (x: Int, y: Int) {
    let (x, y) = (way.dx + rest.dx, way.dy + rest.dy)
    let whole = (x: Int(x.rounded(.towardZero)), y: Int(y.rounded(.towardZero)))
    rest = CGVector(dx: x - Double(whole.x), dy: y - Double(whole.y))
    return whole
  }
}

/// A page that glides on and slows down like on an iPhone.
public struct Coast: Sendable {
  /// Slower than this, in points a second, it has stopped.
  static let least = 20.0
  /// What is left of the speed after a thousandth of a second.
  private static let drag = 0.998
  private var speed: CGVector
  private var rest = CGVector.zero
  init(_ speed: CGVector) { self.speed = speed }
  /// How far it went in this time. Nil once it stands still.
  public mutating func step(_ seconds: Double) -> (x: Int, y: Int)? {
    guard hypot(speed.dx, speed.dy) >= Self.least else { return nil }
    let left = pow(Self.drag, seconds * 1000)
    // The way under a speed that shrinks by the same part each moment.
    let span = (left - 1) / (1000 * log(Self.drag))
    let way = CGVector(dx: speed.dx * span, dy: speed.dy * span)
    speed = CGVector(dx: speed.dx * left, dy: speed.dy * left)
    return Scrolling.whole(way, &rest)
  }
}

/// What a finger finds on the Mac where it comes down.
public struct Spot: Equatable, Sendable {
  /// The window there, with its title bar.
  public var window: CGRect?
  /// Nil when it has no buttons to close it, such as a sheet.
  public var closeButton: CGRect?
  public var isFullScreen = false
  public var canResize = true
  /// What it is on, and what that is in, from the inside out.
  public var roles = [String]()
  /// Scroll bars that are always there. The ones that come and go are only in the way of a finger.
  public var showsBars = false
  public init() {}

  public enum Hold: Equatable, Sendable {
    case scroll
    /// The mouse goes down here and moves with the finger.
    case grab(CGPoint)
    /// The same, on what moves the whole window.
    case window(CGPoint)
  }
  /// Things that only move while the mouse button is down.
  private static let handles: Set = ["AXSlider", "AXValueIndicator", "AXSplitter", "AXHandle", "AXGrowArea", "AXRulerMarker"]

  /// What one moving finger does here, like on a Mac with a touch screen: a window moves by its title
  /// bar and changes size by its edges, sliders slide, and everything else scrolls.
  public func hold(at point: CGPoint, reach: Double, on display: CGRect) -> Hold {
    if let window, !isFullScreen {
      if canResize, let edge = Self.edge(of: window, near: point, reach: reach, on: display) { return .grab(edge) }
      if window.contains(point), point.y - window.minY < titleHeight { return .window(point) }
    }
    if roles.contains(where: Self.handles.contains) || showsBars && roles.contains("AXScrollBar") { return .grab(point) }
    return .scroll
  }
  /// The buttons sit in the middle of the bar, however high an app makes it.
  private var titleHeight: Double {
    guard let window, let closeButton else { return 0 }
    return min(max((closeButton.midY - window.minY) * 2, 22), 80)
  }
  /// The point on the edge or corner that the finger means. It reaches further out than in, where
  /// there is something to scroll.
  static func edge(of window: CGRect, near point: CGPoint, reach: Double, on display: CGRect) -> CGPoint? {
    let (inside, outside) = (min(reach, 6), min(reach, 14))
    guard window.insetBy(dx: -outside, dy: -outside).contains(point) else { return nil }
    func near(_ at: Double, _ low: Double, _ high: Double, _ first: Double, _ last: Double) -> (low: Bool, high: Bool) {
      // An edge at the end of the display has nowhere to go.
      (at < low + inside && low > first + 1, at > high - inside && high < last - 1)
    }
    var x = near(point.x, window.minX, window.maxX, display.minX, display.maxX)
    var y = near(point.y, window.minY, window.maxY, display.minY, display.maxY)
    guard x.low || x.high || y.low || y.high else { return nil }
    // A corner is where two edges meet, and a finger is seldom exactly there.
    let corner = max(min(reach, 14), 6)
    if x.low || x.high { y = (y.low || point.y < window.minY + corner && window.minY > display.minY + 1, y.high || point.y > window.maxY - corner && window.maxY < display.maxY - 1) }
    if y.low || y.high { x = (x.low || point.x < window.minX + corner && window.minX > display.minX + 1, x.high || point.x > window.maxX - corner && window.maxX < display.maxX - 1) }
    // The top edge is thin, and the title bar right below it moves the window.
    if y.low, !x.low, !x.high, point.y >= window.minY { return nil }
    return CGPoint(
      x: x.low ? window.minX + 1 : x.high ? window.maxX - 1 : min(max(point.x, window.minX + 1), window.maxX - 1),
      y: y.low ? window.minY + 1 : y.high ? window.maxY - 1 : min(max(point.y, window.minY + 1), window.maxY - 1))
  }
  /// A window that is thrown to the side fills that half of the screen.
  public static func flick(_ speed: CGVector) -> String? {
    guard abs(speed.dx) > 1600, abs(speed.dx) > abs(speed.dy) * 2 else { return nil }
    return speed.dx < 0 ? "left" : "right"
  }
}
