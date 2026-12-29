import Foundation

/// How loud Swoop itself is, as a part of the Mac's volume. The Mac's volume and other apps stay as they are.
public enum Loudness {
  public static let usual = 0.25
  /// What was saved, or the usual when nothing sensible was.
  public static func from(_ saved: Any?) -> Double {
    guard let saved = saved as? Double, saved.isFinite else { return usual }
    return min(max(saved, 0), 1)
  }
  public static func words(_ loudness: Double) -> String {
    let percent = Int((loudness * 100).rounded())
    return percent == 0 ? "Off" : "\(percent)%"
  }
}
