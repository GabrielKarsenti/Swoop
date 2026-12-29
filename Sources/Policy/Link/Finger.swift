import Foundation

/// A finger that moves on the picture with the hand on. The phone says where it is and what kind of
/// touch it is. Only the Mac knows what is under it, so the Mac decides what that does.
public struct Finger: Codable, Equatable, Sendable {
  public enum Phase: String, Codable, Sendable { case down, move, up, cancel }
  public enum Way: String, Codable, Sendable {
    /// One finger. It scrolls, or moves what a finger can take hold of, such as a window by its title bar.
    case slide
    /// The finger stayed down first, or it is a pencil. The mouse button is down until it lifts.
    case carry
    /// Two fingers. It always scrolls.
    case roll
  }
  public var phase: Phase
  public var way: Way
  /// Where on the picture, from 0 to 1. A finger may leave the picture on its way.
  public var x: Double
  public var y: Double
  /// How fast it went when it lifted, in pictures a second.
  public var speedX: Double
  public var speedY: Double
  /// How far a fingertip reaches from its middle, in widths of the picture.
  public var reach: Double
  public var keys: [HeldKey]?
  public init(_ phase: Phase, _ way: Way, x: Double, y: Double, speedX: Double = 0, speedY: Double = 0, reach: Double = 0, keys: [HeldKey]? = nil) {
    (self.phase, self.way, self.x, self.y) = (phase, way, x, y)
    (self.speedX, self.speedY, self.reach, self.keys) = (speedX, speedY, reach, keys)
  }
  /// Where that is around the display. Nil for what no finger does.
  public func point(on display: CGRect) -> CGPoint? {
    guard x.isFinite, y.isFinite, (-2...3).contains(x), (-2...3).contains(y), display.width > 1, display.height > 1 else { return nil }
    return CGPoint(x: display.minX + x * display.width, y: display.minY + y * display.height)
  }
  /// In points of the display a second.
  public func speed(on display: CGRect) -> CGVector {
    guard speedX.isFinite, speedY.isFinite else { return .zero }
    return CGVector(dx: min(max(speedX, -20), 20) * display.width, dy: min(max(speedY, -20), 20) * display.height)
  }
  /// In points of the display. Never more than a fingertip on a small picture.
  public func reach(on display: CGRect) -> Double { reach.isFinite ? min(max(reach, 0) * display.width, 24) : 0 }
}

/// A key that is held while a finger presses, like on Sidecar's sidebar.
public enum HeldKey: String, Codable, CaseIterable, Sendable { case command, option, control, shift }

/// How fast something moves, from where it was in the last moments. A finger that rests before it
/// lifts has no speed left.
public struct Pacer: Sendable {
  private var seen = [(point: CGPoint, time: Double)]()
  public init() {}
  public mutating func add(_ point: CGPoint, at time: Double) {
    seen.append((point, time))
    seen.removeAll { time - $0.time > 0.1 }
  }
  public func speed(at time: Double) -> CGVector {
    let recent = seen.filter { time - $0.time <= 0.1 }
    guard let first = recent.first, let last = recent.last, last.time - first.time >= 0.008 else { return .zero }
    let span = max(last.time - first.time, time - first.time)
    return CGVector(dx: (last.point.x - first.point.x) / span, dy: (last.point.y - first.point.y) / span)
  }
}
