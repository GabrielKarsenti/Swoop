import CoreGraphics

public enum PillLayout {
  public static let size = CGSize(width: 240, height: 36)
  public static func origin(below icon: CGRect, in usableFrame: CGRect) -> CGPoint {
    let x = min(
      max(usableFrame.minX + 6, icon.midX - size.width / 2),
      usableFrame.maxX - size.width - 6)
    let top = min(usableFrame.maxY, icon.minY) - 6
    return CGPoint(x: (x * 2).rounded() / 2, y: max(usableFrame.minY + 6, top - size.height))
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
  /// Grow from the top left corner, so the words already there don't move. `home` is that corner
  /// of the small pill, which stays where the user put it.
  public static func frame(_ wanted: CGSize, home: CGPoint, in usableFrame: CGRect) -> CGRect {
    let place = CGRect(x: home.x, y: home.y - wanted.height, width: wanted.width, height: wanted.height)
    guard wanted != size else { return place }
    let x = min(max(usableFrame.minX + 6, place.minX), max(usableFrame.minX + 6, usableFrame.maxX - wanted.width - 6))
    // Near the bottom of the screen it grows upward instead.
    return CGRect(x: x, y: max(place.minY, usableFrame.minY + 6), width: wanted.width, height: wanted.height)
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
  /// Below the pill. Above it only when the pill sits too near the bottom edge. Its left edges line
  /// up, so the box stays still while the pill grows to the right.
  public static func answer(
    height: CGFloat, width answerWidth: CGFloat = answerWidth, by pill: CGRect, in usableFrame: CGRect
  ) -> CGRect {
    let below = pill.minY - usableFrame.minY - 12
    let above = usableFrame.maxY - pill.maxY - 12
    let wanted = min(max(40, height), answerLimit)
    let drops = below >= min(wanted, 120) || below >= above
    let fitted = min(wanted, max(40, drops ? below : above))
    let x = min(
      max(usableFrame.minX + 6, pill.minX), usableFrame.maxX - answerWidth - 6)
    return CGRect(
      x: (x * 2).rounded() / 2, y: drops ? pill.minY - 6 - fitted : pill.maxY + 6,
      width: answerWidth, height: fitted)
  }
}
