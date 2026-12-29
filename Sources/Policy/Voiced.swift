import Foundation

/// When somebody could be heard in the sound that the speech models get, in steps of 20 ms. After a sentence the
/// microphone stays open for a moment, and out of a pause with only the room in it a model can make up one more:
/// “Yeah.” Those words have no voice under them. Works with 16000 samples a second and keeps numbers only.
public struct Voiced: Sendable {
  public static let step = 0.02
  private static let size = 320
  /// Above the room by this much, and no further below the voice than that. Thinking out loud on a call is often
  /// 20 dB softer than the sentence before it.
  private static let above: Float = 9
  private static let below: Float = 24
  private static let faintest: Float = -66
  /// Ten minutes, like the sound itself.
  private static let most = 30_000

  /// How loud each step was. Nil where the sound was held back, which says nothing about the room.
  private var levels = [Float?]()
  private var gone = 0
  private var part = [Float]()
  private var low: (x: Float, y: Float) = (0, 0)
  public init() {}

  public mutating func hear(_ samples: [Float]) {
    part += samples
    var at = 0
    // What is lower than a voice, such as a fan or a bump on the desk, doesn't count.
    let keep = Float(1 / (1 + 2 * Double.pi * 160 / 16000))
    while at + Self.size <= part.count {
      var sum: Float = 0
      for sample in part[at..<(at + Self.size)] {
        low = (sample, keep * (low.y + sample - low.x))
        sum += low.y * low.y
      }
      at += Self.size
      let mean = sum / Float(Self.size)
      levels.append(mean < 1e-9 ? nil : 10 * log10(mean))
    }
    part.removeFirst(at)
    guard levels.count > Self.most else { return }
    gone += levels.count - Self.most
    levels.removeFirst(levels.count - Self.most)
  }
  /// The sound begins again at zero.
  public mutating func clear() { self = Voiced() }

  /// The steps with a voice in them between two moments, in seconds since listening began. The room and the
  /// voice are measured in what was heard since `start`.
  private func steps(from start: Double, after: Double, until end: Double) -> [Int] {
    func place(_ seconds: Double) -> Int { min(max(Int((seconds / Self.step).rounded()) - gone, 0), levels.count) }
    let known = levels[place(start)..<max(place(start), place(end))].compactMap { $0 }.sorted()
    guard known.count >= 5 else { return [] }
    let voice = known[known.count * 95 / 100]
    // Somebody who talks without a pause isn't the room.
    let room = min(known[known.count * 10 / 100], voice - 15)
    let least = max(room + Self.above, voice - Self.below, Self.faintest)
    let all = place(after)..<max(place(after), place(end))
    // A key or a cup is over in less than that.
    return all.filter { at in
      guard let level = levels[at], level > least else { return false }
      let near = max(0, at - 3)..<min(levels.count, at + 4)
      return near.filter { levels[$0].map { $0 > least } ?? false }.count >= 4
    }
  }
  /// For how many seconds somebody talked after this moment.
  public func seconds(from start: Double, after: Double, until end: Double) -> Double {
    Double(steps(from: start, after: after, until: end).count) * Self.step
  }
}
