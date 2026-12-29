import Foundation

/// Lets the voice of the person at the microphone through and keeps the room out: fans, keys,
/// music, a TV, people talking further away. What it holds back reaches the speech model as
/// silence, so it can't become words.
///
/// A voice close by is well above the room and about as loud as last time. Both are measured here,
/// in steps of 20 ms, with the rumble below speech taken out first.
public struct VoiceGate: Sendable {
  /// How loud this person usually is at this microphone, in decibels. Nil until they have talked.
  public private(set) var usual: Float?
  /// The person is talking, or was a moment ago.
  public private(set) var isOpen = false
  /// How loud the voice is, for the wave. Nothing while only the room can be heard.
  public private(set) var voice: Float?

  /// Above the room by this much, and no further below the usual voice than that. Once they talk,
  /// how loud they are today counts more.
  private static let above: Float = 9
  private static let below: Float = 12
  private static let within: Float = 10
  private static let faintest: Float = -58
  /// A key or a cup is over in less than this many steps out of the last few.
  private static let needed = 4
  /// Words have small gaps, so it stays open for a while: 0.32 s.
  private static let hold = 16
  /// Pieces of sound kept from before the voice began, so its first sound isn't cut off.
  private static let before = 2
  /// On a call the phone is in the person's hand, and nobody talks as evenly as into a desk
  /// microphone: thinking out loud is often 20 dB softer than the sentence before it. So how loud they
  /// were counts for little there, and it stays open longer.
  private let isFar: Bool
  private var within: Float { isFar ? 24 : Self.within }
  private var hold: Int { isFar ? 40 : Self.hold }
  private var before: Int { isFar ? 4 : Self.before }
  private var similar: Float { isFar ? 24 : Self.similar }
  /// Steps since the voice itself was heard.
  private var quiet = Self.hold
  /// The voice is there right now, apart from how long it stays open after it.
  public var isVoiced: Bool { quiet < Self.hold }
  /// How long silence goes on to the speech model once nobody talks, in pieces.
  private static let settle = 14

  private var room = Room()
  private var filter = Rumble()
  /// Sound that doesn't fill a step yet.
  private var part: [Float] = []
  private var recent: [Bool] = []
  private var left = 0
  private var closed = Self.settle + 1
  private var waiting: [[Float]] = []
  /// The steps that were let through, for how loud this voice is.
  private var loudness = Loudness()
  /// The same before this sentence.
  private var settled = Loudness()
  /// What was said since the last sentence, and the newest 0.6 s of it. The speech model needs
  /// about that long to notice that a sentence is over, and the next one may have begun by then.
  private var sentence = Stretch()
  private var newest: [Float?] = []
  private static let notice = 30
  /// Sound that was held back although it stood out from the room. It counts after all when a
  /// dictation held nothing else: then the quiet voice was the person's own.
  private var doubtful: [[Float]] = []
  private var doubt = Loudness()

  public init(usual: Float? = nil, isFar: Bool = false) {
    self.usual = isFar ? nil : usual.map { min(max($0, -50), -8) }
    self.isFar = isFar
  }

  /// Two tenths of a second, less than the shortest “no”, and about as loud as the sentences
  /// before it. The loudest words of somebody across the room get through, but not as a sentence.
  public var isReal: Bool {
    guard sentence.steps > 9 else { return false }
    guard let now = sentence.loudness.typical, let loudest else { return true }
    return now > loudest - similar
  }
  private static let similar: Float = 9.5
  /// The loudest sentence so far.
  private var loudest: Float?

  /// Takes the next piece of sound, about a tenth of a second, and gives back what the speech model
  /// should hear now. `talking` means it has words of an unfinished sentence, which end with silence.
  public mutating func hear(_ samples: [Float], rate: Double, talking: Bool) -> [[Float]] {
    let was = isOpen
    let stood = listen(samples, rate: rate)
    if isOpen || was && left > 0 {
      closed = 0
      defer { waiting = [] }
      return waiting + [samples]
    }
    closed += 1
    if stood { doubtful.append(samples) }
    if doubtful.count > 250 { doubtful.removeFirst() }
    // It may turn out to be the start of a word, so it waits for the next piece.
    waiting.append(samples)
    guard waiting.count > before else { return [] }
    let old = waiting.removeFirst()
    return talking || closed <= Self.settle ? [[Float](repeating: 0, count: old.count)] : []
  }

  /// True when something stood out from the room but was too quiet to be this person.
  private mutating func listen(_ samples: [Float], rate: Double) -> Bool {
    let size = max(1, Int(rate / 50))
    part += samples
    var at = 0
    var peak: Float?
    var stood = 0
    isOpen = left > 0
    while at + size <= part.count {
      let level = filter.level(part[at..<(at + size)], rate: rate)
      at += size
      let floor = room.hear(level, voice: loudness.typical ?? usual ?? -28)
      let near = max(usual.map { $0 - Self.below } ?? Self.faintest, loudness.typical.map { $0 - within } ?? Self.faintest)
      let start = max(floor + Self.above, near, Self.faintest)
      recent = recent.suffix(6) + [level > start]
      if level > floor + Self.above, level <= near { doubt.hear(level); stood += 1 }
      if recent.filter({ $0 }).count >= Self.needed || left > 0 && level > max(start - 5, floor + 5) {
        left = hold
      } else if left > 0 {
        left -= 1
      }
      let spoken = left > 0 && level > start - 5
      newest = newest.suffix(Self.notice - 1) + [spoken ? level : nil]
      if left > 0 { isOpen = true }
      quiet = spoken ? 0 : min(quiet + 1, Self.hold)
      guard spoken else { continue }
      loudness.hear(level)
      sentence.hear(level)
      peak = max(peak ?? level, level)
    }
    part.removeFirst(at)
    voice = isOpen ? peak ?? voice.map { $0 - 6 } : nil
    return stood >= 3
  }

  /// The sentence is over. What was said after its last pause belongs to the next one. How loud
  /// somebody else was says nothing about this person.
  public mutating func next(own: Bool = true) {
    if !own {
      loudness = settled
    } else if isReal, let now = sentence.loudness.typical {
      loudest = max(loudest ?? now, now)
    }
    settled = loudness
    sentence = Stretch()
    for level in newest { if let level { sentence.hear(level) } }
  }
  /// Nothing more comes. A quiet voice is taken after all when there was no other: a whisper, or
  /// the person talking softly. Somebody on TV is further below the usual voice than that.
  public mutating func finish(gently: Bool = false, whispered: Bool = false) -> [[Float]] {
    defer { (waiting, doubtful) = ([], []) }
    guard gently, loudness.typical == nil, !doubtful.isEmpty, let quiet = doubt.typical else { return [] }
    guard whispered || usual.map({ quiet > $0 - Self.softly }) ?? true else { return [] }
    loudness = doubt
    murmur = quiet
    sentence = Stretch(steps: 10, loudness: doubt)
    return doubtful
  }
  private static let softly: Float = 15
  /// How loud the quiet voice was that was taken after all.
  private var murmur: Float?
  /// What to remember for next time, once the words turned out to be real ones. The loudest
  /// sentence was the person's own, whatever else was heard. It goes down slowly, so that a TV in
  /// the background doesn't become the usual voice.
  public var learned: Float? {
    // One quiet dictation says little about the next one, and a whisper nothing.
    if let murmur { return usual.map { murmur > $0 - Self.softly ? $0 + (murmur - $0) * 0.1 : $0 } }
    let last = isReal ? sentence.loudness.typical : nil
    guard let now = [loudest, last].compactMap({ $0 }).max() else { return usual }
    guard let usual else { return now }
    return usual + (now - usual) * (now > usual ? 0.5 : 0.1)
  }
  /// How high the wave goes, from 0 to 1. Normal talking fills about half of it.
  public var swing: Double {
    guard let voice else { return 0 }
    let normal = max(usual ?? -30, loudness.typical ?? -60)
    return Double(min(max((voice - normal + 16) / 30, 0), 1))
  }

  /// The quietest part of the last three seconds. A fan is steady, and a voice goes up and down, so
  /// someone who talks without a pause, or from the first moment on, doesn't count as the room.
  private struct Room: Sendable {
    private var last: [Float] = []
    private var at = 0
    private var floor: Float = -70
    private var steady = false
    mutating func hear(_ level: Float, voice: Float) -> Float {
      if last.count < 150 { last.append(level) } else { last[at % 150] = level }
      at += 1
      if at % 5 == 0 || at < 10 {
        let sorted = last.sorted()
        floor = sorted[sorted.count * 15 / 100]
        steady = sorted[sorted.count * 85 / 100] - floor < 6
      }
      let known = steady && (last.count >= 75 || floor < voice - 10)
      return known ? floor : min(floor, voice - 24)
    }
  }
  private struct Stretch: Sendable {
    var steps = 0
    var loudness = Loudness()
    mutating func hear(_ level: Float) {
      steps += 1
      loudness.hear(level)
    }
  }
  /// The usual loudness of a voice: the louder half of its steps.
  private struct Loudness: Sendable {
    private var steps: [Float] = []
    private var at = 0
    private(set) var typical: Float?
    mutating func hear(_ level: Float) {
      if steps.count < 400 { steps.append(level) } else { steps[at % 400] = level }
      at += 1
      guard steps.count >= 12, at % 6 == 0 else { return }
      let sorted = steps.sorted()
      typical = sorted[sorted.count * 7 / 10]
    }
  }
  /// Takes out what is lower than a voice, such as a fan, traffic or a bump on the desk.
  private struct Rumble: Sendable {
    private var one: (x: Float, y: Float) = (0, 0)
    private var two: (x: Float, y: Float) = (0, 0)
    mutating func level(_ samples: ArraySlice<Float>, rate: Double) -> Float {
      let keep = Float(1 / (1 + 2 * Double.pi * 160 / rate))
      var sum: Float = 0
      for sample in samples {
        let first = keep * (one.y + sample - one.x)
        one = (sample, first)
        let second = keep * (two.y + first - two.x)
        two = (first, second)
        sum += second * second
      }
      return 10 * log10(max(sum / Float(max(samples.count, 1)), 1e-9))
    }
  }
}
