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
}
