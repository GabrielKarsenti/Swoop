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

  public static let answerWidth: CGFloat = 340
  public static let answerLimit: CGFloat = 320
  /// Below the pill. Above it only when the pill sits too near the bottom edge.
  public static func answer(height: CGFloat, by pill: CGRect, in usableFrame: CGRect) -> CGRect {
    let below = pill.minY - usableFrame.minY - 12
    let above = usableFrame.maxY - pill.maxY - 12
    let wanted = min(max(40, height), answerLimit)
    let drops = below >= min(wanted, 120) || below >= above
    let fitted = min(wanted, max(40, drops ? below : above))
    let x = min(
      max(usableFrame.minX + 6, pill.midX - answerWidth / 2), usableFrame.maxX - answerWidth - 6)
    return CGRect(
      x: (x * 2).rounded() / 2, y: drops ? pill.minY - 6 - fitted : pill.maxY + 6,
      width: answerWidth, height: fitted)
  }
}
