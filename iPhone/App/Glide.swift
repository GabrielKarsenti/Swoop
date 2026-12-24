import SwiftUI

/// A paper plane and the line it leaves. The line moves with the voice.
struct Glide: View {
  let loudness: () -> Double
  let isLive: Bool
  @State private var trail = Trail()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  var body: some View {
    TimelineView(.animation(paused: !isLive || reduceMotion)) { time in
      Canvas { context, size in
        let now = time.date.timeIntervalSinceReferenceDate
        let points = trail.points(at: now, loudness: isLive ? loudness() : 0)
        let end = size.width * 0.8
        let middle = size.height * 0.56
        let place = { (n: Int) in
          CGPoint(x: end * Double(n) / Double(points.count - 1), y: middle - points[n] * size.height * 0.42)
        }
        var line = Path()
        line.move(to: place(0))
        for n in points.indices.dropFirst() {
          let (from, to) = (place(n - 1), place(n))
          line.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
        }
        let last = place(points.count - 1)
        line.addLine(to: last)
        context.stroke(
          line, with: .linearGradient(Gradient(colors: [.swoop.opacity(0), .swoop]), startPoint: .zero, endPoint: CGPoint(x: end, y: 0)),
          style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        // The nose follows the way the line is going.
        let before = place(points.count - 4)
        let plane = min(size.height * 0.5, 44)
        context.translateBy(x: last.x + plane * 0.32, y: last.y - plane * 0.1)
        context.rotate(by: .radians(atan2(last.y - before.y, last.x - before.x) * 0.6 + 0.5))
        context.draw(
          context.resolve(Text(Image(systemName: "paperplane.fill")).font(.system(size: plane)).foregroundStyle(Color.swoop)), at: .zero)
      }
    }
  }
}
/// Heights of the line, newest last.
private final class Trail {
  private var heights = [Double](repeating: 0, count: 64)
  private var smooth = 0.0
  private var last = 0.0
  func points(at now: Double, loudness: Double) -> [Double] {
    if now - last > 1 { last = now }
    while last < now {
      last += 1.0 / 60
      smooth += (loudness - smooth) * 0.12
      heights.removeFirst()
      heights.append(sin(last * 5.2) * (0.1 + smooth * 0.9))
    }
    return heights
  }
}
