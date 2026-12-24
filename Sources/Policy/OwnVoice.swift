import Foundation

/// Knows one person's voice, so that other people and the TV can be left out. A voice is a list of
/// numbers that a small model on this Mac makes from a sentence. The words can't be read back from
/// it. Two sentences by the same person give lists that point the same way.
public struct OwnVoice: Codable, Sendable, Equatable {
  /// One sentence: whose voice it sounds like, and how long somebody talked.
  public struct Sample: Sendable, Equatable {
    public let voice: [Float]
    public let seconds: Double
    /// Nil when the numbers can't be a voice.
    public init?(_ voice: [Float], seconds: Double) {
      let size = voice.reduce(0) { $0 + $1 * $1 }.squareRoot()
      guard (16...1024).contains(voice.count), size.isFinite, size > 1e-6, seconds > 0, seconds.isFinite else { return nil }
      self.voice = voice.map { $0 / size }
      self.seconds = seconds
    }
  }
  /// The sentences a voice was learned from, put together. Longer ones count for more.
  private struct Print: Codable, Sendable, Equatable {
    var sum: [Float] = []
    var seconds = 0.0
    func likeness(_ sample: Sample) -> Float? {
      guard sum.count == sample.voice.count else { return nil }
      let size = sum.reduce(0) { $0 + $1 * $1 }.squareRoot()
      return size > 1e-6 ? zip(sum, sample.voice).reduce(0) { $0 + $1.0 * $1.1 } / size : nil
    }
    /// What was learned long ago fades, since voices change.
    mutating func add(_ sample: Sample) {
      let weight = Float(min(sample.seconds, 6))
      if sum.count != sample.voice.count { (sum, seconds) = ([Float](repeating: 0, count: sample.voice.count), 0) }
      if seconds > 60 {
        sum = sum.map { $0 * Float(60 / seconds) }
        seconds = 60
      }
      sum = zip(sum, sample.voice).map { $0 + $1 * weight }
      seconds += Double(weight)
    }
  }
  private var first = Print()
  /// The same voice sounds different through every microphone.
  private var places: [String: Print] = [:]
  /// Sentences in a row that didn't fit what was learned so far.
  private var odd = 0

  /// Seconds of talking before it is sure enough to leave anyone out.
  public static let enough = 12.0
  private static let familiar = 8.0
  /// A sentence this much like the voice is certainly that person's.
  private static let certain: Float = 0.55
  /// How much alike a sentence has to be. Measured with one person and 24 other voices: the
  /// person's own are nearly always above it and the others below. Short ones say less.
  private static func limit(_ seconds: Double) -> Float { seconds < 0.55 ? 0.24 : seconds < 1 ? 0.34 : 0.42 }
  /// A new microphone gets this much more room.
  private static let room: Float = 0.08

  public init() {}
  public var learned: Double { min(first.seconds, Self.enough) }
  public var isReady: Bool { first.seconds >= Self.enough }
  public func isFamiliar(with place: String) -> Bool { (places[place]?.seconds ?? 0) >= Self.familiar }
  public func likeness(_ sample: Sample, at place: String) -> Float? {
    let here = places[place].flatMap { $0.seconds >= 3 ? $0.likeness(sample) : nil }
    return [first.likeness(sample), here].compactMap { $0 }.max()
  }

  /// Sentences somebody dictated on purpose. Until the voice is known, they are how it is learned.
  /// Later only those that are surely the same person's count.
  public mutating func learn(_ samples: [Sample], at place: String) {
    let samples = samples.filter { $0.seconds >= 0.8 }
    guard isReady else {
      for sample in samples where !isReady {
        if first.seconds >= 2, let like = first.likeness(sample), like < 0.35 {
          odd += 1
          // It started with somebody else.
          if odd >= 4 { (first, odd) = (Print(), 0) } else { continue }
        }
        odd = 0
        first.add(sample)
      }
      if isReady { places[place] = first }
      return
    }
    let all = samples.compactMap { sample in likeness(sample, at: place).map { (sample, $0) } }
    // On a new microphone everything sounds a little different, so there the best one leads.
    let best = all.map(\.1).max() ?? 0
    let limit = isFamiliar(with: place) ? Self.certain : max(0.4, best - 0.12)
    for (sample, like) in all where like >= limit { places[place, default: Print()].add(sample) }
  }
  /// The person says that these were theirs.
  public mutating func claim(_ samples: [Sample], at place: String) {
    for sample in samples where sample.seconds >= 0.5 { places[place, default: Print()].add(sample) }
  }

  /// One stretch of listening. Once somebody was clearly the person, a voice much less like theirs
  /// is somebody else, whatever the microphone.
  public struct Talk: Sendable {
    private var best: Float = 0
    private var other = false
    /// The last sentence was left out, but only just. It may have been the person after all.
    public private(set) var isClose = false
    public init() {}
    /// Whether this sentence is the person's. Without a sample it was too short to tell, and goes
    /// with the one before it.
    public mutating func isOwn(_ sample: Sample?, by known: OwnVoice, at place: String, ended: Bool) -> Bool {
      isClose = false
      guard known.isReady else { return true }
      guard let sample, let like = known.likeness(sample, at: place) else { return !other }
      let sure = OwnVoice.limit(sample.seconds)
      let limit = known.isFamiliar(with: place) ? sure : max(sure - OwnVoice.room, min(best - 0.25, sure))
      let own = like >= limit
      isClose = !own && like >= limit - OwnVoice.room
      if ended {
        other = !own
        if own, sample.seconds >= 0.8 { best = max(best, like) }
      }
      return own
    }
  }
}
