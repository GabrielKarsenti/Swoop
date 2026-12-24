import CoreGraphics
import Foundation

public enum PillLayout {
  public static let size = CGSize(width: 240, height: 36)
  /// Dictation without its words: only a wave, in the middle of where the small pill would be.
  public static let wave = CGSize(width: 72, height: 28)
  /// How tall the wave gets, from 0 to 1, for a loudness. Quiet talking already shows, and a
  /// silent room doesn't.
  public static func swing(_ level: Float) -> CGFloat {
    guard level > 0 else { return 0 }
    return min(max((20 * CGFloat(log10(level)) + 50) / 26, 0), 1)
  }

  /// The width once the words don't fit in the small pill.
  public static let wide: CGFloat = 380
  /// What sits beside the words: the close button, the mic and the space around them.
  public static let sides: CGFloat = 68
  /// The pill that shows these words in full: small, then wide, then taller.
  /// `height` gives the height of the words at a width, and `line` is one line of them.
  /// `extra` is what else sits beside the words, such as pasted pictures.
  public static func fit(
    line: CGFloat, limit: Int, wide keep: Bool = false, extra: CGFloat = 0, height: (CGFloat) -> CGFloat
  ) -> CGSize {
    let sides = sides + extra
    let small = size.width - sides
    // One line that fits needs nothing more.
    if !keep, height(small) < line * 1.5 { return size }
    let tall = min(height(wide - sides), line * CGFloat(max(limit, 1)))
    return CGSize(width: wide, height: max(size.height, (tall + 20).rounded(.up)))
  }
  /// Where the person keeps the box: the middle of the small pill, as a share of the screen's width
  /// and height from the bottom left, and the screen it is on.
  public struct Spot: Codable, Equatable, Sendable {
    public var x, y: Double
    public var screen: String?
    public init(x: Double, y: Double, screen: String? = nil) { (self.x, self.y, self.screen) = (x, y, screen) }
    /// Until they move it: at the bottom, in the middle.
    public static let start = Spot(x: 0.5, y: 0)
  }
  /// The edge that stays still when the pill grows. In the middle of the screen both move.
  public enum Side: Equatable, Sendable { case left, center, right }
  private static let margin: CGFloat = 28
  /// The top left corner of the small pill for a spot. It always lands on the screen.
  public static func home(_ spot: Spot, in usableFrame: CGRect) -> CGPoint {
    let x = usableFrame.minX + usableFrame.width * spot.x - size.width / 2
    let y = usableFrame.minY + usableFrame.height * spot.y - size.height / 2
    let low = spot == .start || spot.y <= 0 ? usableFrame.minY + margin : usableFrame.minY + 6
    return CGPoint(
      x: (min(max(x, usableFrame.minX + 6), usableFrame.maxX - size.width - 6) * 2).rounded() / 2,
      y: (min(max(y, low), usableFrame.maxY - size.height - 6) * 2).rounded() / 2 + size.height)
  }
  public static func spot(home: CGPoint, in usableFrame: CGRect, screen: String? = nil) -> Spot {
    guard usableFrame.width > 0, usableFrame.height > 0 else { return .start }
    return Spot(
      x: Double((home.x + size.width / 2 - usableFrame.minX) / usableFrame.width),
      y: Double((home.y - size.height / 2 - usableFrame.minY) / usableFrame.height), screen: screen)
  }
  public static func side(home: CGPoint, in usableFrame: CGRect) -> Side {
    let share = (home.x + size.width / 2 - usableFrame.minX) / max(usableFrame.width, 1)
    return share < 0.35 ? .left : share > 0.65 ? .right : .center
  }
  /// In the lower half of the screen the pill grows upward.
  private static func rises(_ home: CGPoint, _ usableFrame: CGRect) -> Bool { home.y - size.height / 2 < usableFrame.midY }

  /// Grow away from the nearest edge of the screen, so the words already there move as little as
  /// possible. `home` is the top left corner of the small pill, which stays where the user put it.
  public static func frame(_ wanted: CGSize, home: CGPoint, in usableFrame: CGRect) -> CGRect {
    if wanted == wave {
      return CGRect(
        x: home.x + (size.width - wave.width) / 2, y: home.y - (size.height + wave.height) / 2,
        width: wave.width, height: wave.height)
    }
    let small = CGRect(x: home.x, y: home.y - size.height, width: size.width, height: size.height)
    guard wanted != size else { return small }
    let left: CGFloat
    switch side(home: home, in: usableFrame) {
    case .left: left = small.minX
    case .center: left = small.midX - wanted.width / 2
    case .right: left = small.maxX - wanted.width
    }
    let bottom = rises(home, usableFrame) ? small.minY : small.maxY - wanted.height
    let x = min(max(usableFrame.minX + 6, left), max(usableFrame.minX + 6, usableFrame.maxX - wanted.width - 6))
    let y = min(max(usableFrame.minY + 6, bottom), max(usableFrame.minY + 6, usableFrame.maxY - wanted.height - 6))
    return CGRect(x: (x * 2).rounded() / 2, y: y, width: wanted.width, height: wanted.height)
  }
  /// The home of a pill that was dragged while it had this frame.
  public static func home(dragged frame: CGRect, in usableFrame: CGRect) -> CGPoint {
    let middle = CGPoint(x: frame.midX - size.width / 2, y: frame.midY + size.height / 2)
    guard frame.size != wave, frame.size != size else { return middle }
    // The edge it grew from tells where the small pill is.
    for side in [Side.center, .left, .right] {
      let x = side == .left ? frame.minX : side == .right ? frame.maxX - size.width : middle.x
      let low = CGPoint(x: x, y: frame.minY + size.height)
      let home = rises(low, usableFrame) ? low : CGPoint(x: x, y: frame.maxY)
      if Self.side(home: home, in: usableFrame) == side { return home }
    }
    return middle
  }

  public static let answerWidth: CGFloat = 340
  public static let answerWide: CGFloat = 560
  public static let answerLimit: CGFloat = 320
  /// The narrowest box in which every line that can finish on one row does. `lines` are the widths
  /// of the lines without wrapping, `sides` is the space around them, and `height` gives the
  /// height of the box at a width.
  public static func answerWidth(
    lines: [CGFloat], sides: CGFloat, in room: CGFloat, height: (CGFloat) -> CGFloat
  ) -> CGFloat {
    let most = max(size.width, min(answerWide, room - 12))
    let whole = lines.filter { $0 + sides <= most }
    let needed = max(size.width, ((whole.max() ?? 0) + sides).rounded(.up))
    let long = lines.filter { $0 + sides > most }
    guard !long.isEmpty else { return min(most, needed) }
    // Paragraphs wrap at any width. Take the one that leaves the least empty space.
    var best = (width: most, cost: CGFloat.infinity)
    for width in stride(from: min(most, max(needed, answerWidth)), through: most, by: 10) {
      let tall = height(width)
      // A word or two alone on the last row looks cut off.
      let stubs = long.filter {
        let rows = $0 * 1.03 / (width - sides)
        return rows - rows.rounded(.down) < 0.25
      }
      let hidden = max(0, tall - answerLimit)
      let cost = width * (min(tall, answerLimit) + hidden * 3) * (1 + 0.2 * CGFloat(stubs.count) / CGFloat(long.count))
      if cost < best.cost { best = (width, cost) }
    }
    return best.width
  }
  /// Below the pill. Above it only when the pill sits too near the bottom edge. It lines up with the
  /// edge the pill grows from, so the box stays still while the pill grows.
  public static func answer(
    height: CGFloat, width answerWidth: CGFloat = answerWidth, by pill: CGRect, side: Side = .left, in usableFrame: CGRect
  ) -> CGRect {
    let below = pill.minY - usableFrame.minY - 12
    let above = usableFrame.maxY - pill.maxY - 12
    let wanted = min(max(40, height), answerLimit)
    let drops = below >= min(wanted, 120) || below >= above
    let fitted = min(wanted, max(40, drops ? below : above))
    let left = side == .left ? pill.minX : side == .right ? pill.maxX - answerWidth : pill.midX - answerWidth / 2
    let x = min(max(usableFrame.minX + 6, left), usableFrame.maxX - answerWidth - 6)
    return CGRect(
      x: (x * 2).rounded() / 2, y: drops ? pill.minY - 6 - fitted : pill.maxY + 6,
      width: answerWidth, height: fitted)
  }
}
