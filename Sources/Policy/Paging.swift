import Foundation

/// How far one scroll goes.
public enum Paging {
  /// A fifth of the screen stays in view, so nothing between two looks is missed.
  public static func points(screens: Int, height: Double) -> Int {
    Int(min(max(height, 100), 3000) * 0.8) * min(max(screens, 1), 10)
  }
  /// Some apps ignore or shorten one large turn of the wheel.
  public static func parts(of points: Int, most: Int = 120) -> [Int] {
    guard points > 0, most > 0 else { return [] }
    return Array(repeating: most, count: points / most) + (points % most > 0 ? [points % most] : [])
  }
  /// A scroll bar goes from 0 at the top to 1 at the bottom. Up is 1, down is -1.
  public static func isAtEnd(_ place: Double, direction: Int) -> Bool {
    direction < 0 ? place >= 0.999 : place <= 0.001
  }
  /// Where the scroll bar goes. Without the height of the content, a tenth of the way.
  public static func bar(from place: Double, direction: Int, points: Int, visible: Double, content: Double?) -> Double {
    let hidden = (content ?? 0) - visible
    let step = hidden > 1 ? Double(points) / hidden : 0.1
    return min(max(place - Double(direction) * step, 0), 1)
  }
}

extension Plan {
  /// A scroll that they didn't ask for is there to read what comes next, also when the model forgot to say so.
  public func readsOn(for said: String) -> Bool {
    switch moves.last {
    case .scroll: break
    case .mouse(let step): guard case .wheel = step.kind, step.keys.isEmpty else { return false }
    default: return false
    }
    return said.range(of: #"(?i)\b(?:scroll\w*|page (?:up|down)|(?:go|move|a bit|little|further|all the way) (?:up|down)|(?:to|at) the (?:top|bottom|end))\b"#, options: .regularExpression) == nil
  }
}
