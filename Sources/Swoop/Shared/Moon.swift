import SwiftUI

/// The sign for keeping the Mac awake, from Noctal: tonight's moon while it may sleep, and the sun while it is
/// kept awake. Both share one disc, so the moon shrinks into the sun as the rays grow out of it, and back.
/// Put `.animation(…, value: isOn)` around it.
struct Moon: View {
  let isOn: Bool
  var size: CGFloat = 20
  /// For a place with one color, such as a list.
  var tint: Color?
  @Environment(\.accessibilityReduceMotion) private var isCalm
  private var sun: Color { tint ?? Color(light: 0xD98200, dark: 0xFFC933) }
  private var moon: Color { tint ?? .primary }

  var body: some View {
    let rect = CGRect(x: 0, y: 0, width: size, height: size)
    let disc = MoonShape.disc(in: rect)
    let lit = MoonShape.lit(MoonShape.angle(at: .now), in: rect)
    let craters = MoonShape.craters(in: rect)
    ZStack {
      ZStack {
        // The dark part stays a little visible, so a new moon isn't an empty place.
        Path(disc.subtracting(lit)).fill(moon.opacity(0.28))
        Path(lit.subtracting(craters)).fill(moon)
        Path(lit.intersection(craters)).fill(moon.opacity(0.68))
      }
      .scaleEffect(isOn && !isCalm ? MoonShape.sunScale : 1).opacity(isOn ? 0 : 1)
      Path(disc).fill(sun).scaleEffect(isOn || isCalm ? MoonShape.sunScale : 1).opacity(isOn ? 1 : 0)
      Path(MoonShape.rays(in: rect)).fill(sun)
        .scaleEffect(isOn || isCalm ? 1 : 0.5).rotationEffect(.degrees(isOn || isCalm ? 0 : -45)).opacity(isOn ? 1 : 0)
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// The moon and the sun on a grid of 24.
enum MoonShape {
  private static let radius: CGFloat = 9.6
  /// How far the disc shrinks to become the sun, which leaves room for the rays.
  static let sunScale: CGFloat = 5.3 / radius

  /// Between the sun and the moon as seen from here, in degrees: 0 is a new moon and 180 a full one.
  /// From Meeus, Astronomical Algorithms, chapter 48, with its largest terms.
  static func angle(at date: Date) -> Double {
    let t = (date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545) / 36_525
    let (d, sun, moon) = (297.8501921 + 445_267.1114034 * t, 357.5291092 + 35_999.0502909 * t, 134.9633964 + 477_198.8675055 * t)
    func sine(_ degrees: Double) -> Double { sin(degrees * .pi / 180) }
    let around = 6.289 * sine(moon) - 2.1 * sine(sun) + 1.274 * sine(2 * d - moon) + 0.658 * sine(2 * d) + 0.214 * sine(2 * moon) + 0.11 * sine(d)
    let whole = (d + around).truncatingRemainder(dividingBy: 360)
    return whole < 0 ? whole + 360 : whole
  }
  private static func grid(_ rect: CGRect) -> CGAffineTransform {
    let scale = min(rect.width, rect.height) / 24
    return CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale).scaledBy(x: scale, y: scale)
  }
  private static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, in rect: CGRect) -> CGPath {
    var grid = grid(rect)
    return CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: &grid)
  }
  static func disc(in rect: CGRect) -> CGPath { circle(12, 12, radius, in: rect) }
  static func craters(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    for (x, y, r) in [(8.9, 8.7, 2.3), (14.9, 11.6, 1.6), (10.2, 15.7, 1.7), (15.6, 16.6, 1.1)] { path.addPath(circle(x, y, r, in: rect)) }
    return path
  }
  /// The lit part, as seen from north of the equator: the right side while it grows, the left while it shrinks.
  static func lit(_ angle: Double, in rect: CGRect) -> CGPath {
    let side: CGFloat = angle < 180 ? 1 : -1
    let edge = side * cos(angle * .pi / 180)
    let turns = (0...48).map { CGFloat($0) / 48 * .pi - .pi / 2 }
    func point(_ turn: CGFloat, _ width: CGFloat) -> CGPoint { CGPoint(x: 12 + width * radius * cos(turn), y: 12 + radius * sin(turn)) }
    let path = CGMutablePath()
    path.addLines(between: turns.map { point($0, side) } + turns.reversed().map { point($0, edge) }, transform: grid(rect))
    path.closeSubpath()
    return path
  }
  static func rays(in rect: CGRect) -> CGPath {
    let path = CGMutablePath()
    let ray = CGPath(roundedRect: CGRect(x: -0.95, y: -11, width: 1.9, height: 3.7), cornerWidth: 0.95, cornerHeight: 0.95, transform: nil)
    for step in 0..<8 {
      path.addPath(ray, transform: CGAffineTransform(translationX: 12, y: 12).rotated(by: CGFloat(step) * .pi / 4).concatenating(grid(rect)))
    }
    return path
  }
}
