import AVFoundation
import Policy
import SoundAnalysis

/// What Swoop listens through. Only the voice of the person at the microphone comes out as sound;
/// the rest of the room comes out as silence. Everything happens on this Mac.
@MainActor
final class NearVoice {
  private var gate: VoiceGate
  private let sounds = SoundCheck()
  let source: String
  /// Levels are kept without the input volume, so turning that up or down changes nothing.
  private let gain: Float
  private let preferences: UserDefaults
  /// The person's own voice, when only that one counts.
  private let known: KnownVoice?
  private var talk = OwnVoice.Talk()
  /// Whose voice this sentence is.
  private enum Owner { case unknown, own, other }
  private var owner = Owner.unknown
  /// Seconds of sound since the last look at whose voice it is.
  private var fresh = 0.0
  /// A whisper has no voice to compare.
  private var isWhisper = false
  private var own = [OwnVoice.Sample]()
  /// Sentences left out because they sounded like someone else, and those of them that only just did.
  private(set) var others = [OwnVoice.Sample]()
  private(set) var close = [OwnVoice.Sample]()
  init(_ microphone: Microphone, _ preferences: UserDefaults, known: KnownVoice) {
    source = microphone.source
    gain = microphone.gain
    self.preferences = preferences
    // A phone was paired by this person, and there is no screen to put a mistake right.
    self.known = known.isOn && (!microphone.isFar || microphone.isHere) ? known : nil
    gate = VoiceGate(usual: Self.levels(preferences)[source].map { $0 + microphone.gain }, isFar: microphone.isFar)
  }
  private static func levels(_ preferences: UserDefaults) -> [String: Float] {
    preferences.dictionary(forKey: "voiceLevels")?.compactMapValues { ($0 as? NSNumber)?.floatValue } ?? [:]
  }
  /// What the speech model should hear now. `talking` means a sentence has begun.
  func hear(_ chunk: Microphone.Chunk, talking: Bool) -> [Microphone.Chunk] {
    sounds.hear(chunk)
    let pieces = gate.hear(chunk.samples, rate: chunk.rate, talking: talking)
    if gate.isOpen { fresh += Double(chunk.samples.count) / chunk.rate }
    return pieces.map { Microphone.Chunk($0, rate: chunk.rate) }
  }
  /// How high the wave goes. It stays down for somebody else.
  var swing: Float { owner == .other ? 0 : Float(gate.swing) }
  /// Somebody close by is talking right now.
  var isTalking: Bool { gate.isVoiced }
  /// Asks whose voice this is, again and again as more of the sentence is heard. Call it before
  /// the helper goes on to the next sentence.
  func look(_ voice: Worker, ended: Bool) async {
    guard let known, !isWhisper, ended || known.voice.isReady && fresh >= 0.5 else { return }
    fresh = 0
    if sounds.isHushed { return owner = .own }
    // Words are never lost because this went wrong.
    guard let reply = try? await voice.call(Request(op: "voice")) else { return owner = .own }
    let sample = reply.voice.flatMap { OwnVoice.Sample($0, seconds: reply.seconds ?? 0) }
    owner = talk.isOwn(sample, by: known.voice, at: source, ended: ended) ? .own : .other
    #if LAB
      if ended, let sample {
        Lab.sent.append(String(format: "  voice %.2f over %.1f s: ", known.voice.likeness(sample, at: source) ?? -1, sample.seconds) + "\(owner)")
      }
    #endif
    guard ended, let sample, gate.isReal, sounds.mayBeSpeech else { return }
    if owner == .own { return own.append(sample) }
    others.append(sample)
    if talk.isClose { close.append(sample) }
  }
  /// Somebody spoke in this sentence. The speech model can make up a word, often a “thank you” in
  /// some language, from a noise.
  var isReal: Bool {
    gate.isReal && sounds.mayBeSpeech && (owner == .own || isWhisper || known?.voice.isReady != true)
  }
  #if LAB
    /// For the log of a test.
    var why: String { " (loud enough \(gate.isReal), speech \(sounds.mayBeSpeech), \(owner))" }
  #endif
  /// It sounds like somebody else, however quiet it was.
  var isOthers: Bool { owner == .other && !isWhisper }
  /// Not only noise, however quiet it was.
  var mayBeSpeech: Bool { sounds.mayBeSpeech }
  /// It may have been the person after all.
  var isClose: Bool { isSomeoneElse && talk.isClose }
  /// Somebody spoke, and it wasn't this person.
  var isSomeoneElse: Bool { gate.isReal && sounds.mayBeSpeech && owner == .other && !isWhisper }
  func next() {
    gate.next(own: owner != .other)
    sounds.next()
    owner = .unknown
  }
  /// The end. `gently` takes a quiet voice after all when there was no other.
  func finish(gently: Bool, rate: Double) async -> [Microphone.Chunk] {
    await sounds.finish()
    let murmured = gate.finish(gently: gently, whispered: sounds.whispered)
    isWhisper = !murmured.isEmpty && sounds.whispered
    return murmured.map { Microphone.Chunk($0, rate: rate) }
  }
  /// Those words were the person's own, so this is how loud they are here, and how they sound.
  func learn() {
    known?.learn(own, at: source)
    // Each sentence counts once, also in a long talk.
    own = []
    guard let level = gate.learned else { return }
    var all = Self.levels(preferences)
    all[source] = level - gain
    preferences.set(all, forKey: "voiceLevels")
  }
}

/// macOS's own sound recognizer, to tell talking from music, dishes and keys.
private final class SoundCheck: NSObject, SNResultsObserving, @unchecked Sendable {
  private let queue = DispatchQueue(label: "swoop.sounds", qos: .userInitiated)
  private let lock = NSLock()
  private var analyzer: SNAudioStreamAnalyzer?
  private var format: AVAudioFormat?
  private var at: AVAudioFramePosition = 0
  // Of this sentence.
  private var looks = 0
  private var best = 0.0
  private var hush = 0.0
  /// Of everything so far.
  private var whisper = 0.0

  /// A whisper is as quiet as a TV across the room, but it sounds different.
  var whispered: Bool { lock.withLock { whisper > 0.4 } }
  /// The same for this sentence alone.
  var isHushed: Bool { lock.withLock { hush > 0.4 } }
  /// Only a clear no counts. Until enough was heard, it may be speech.
  var mayBeSpeech: Bool { lock.withLock { looks < 3 || best > 0.15 } }
  func next() { lock.withLock { (looks, best, hush) = (0, 0, 0) } }
  func hear(_ chunk: Microphone.Chunk) { queue.async { self.look(at: chunk) } }
  func finish() async {
    await withCheckedContinuation { done in
      queue.async {
        self.analyzer?.completeAnalysis()
        self.analyzer = nil
        done.resume()
      }
    }
  }
  private func look(at chunk: Microphone.Chunk) {
    let samples = chunk.samples
    guard !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: chunk.rate, channels: 1),
      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
    else { return }
    if self.format != format || analyzer == nil {
      let fresh = SNAudioStreamAnalyzer(format: format)
      guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return }
      request.windowDuration = CMTime(seconds: 1, preferredTimescale: 16000)
      request.overlapFactor = 0.75
      guard (try? fresh.add(request, withObserver: self)) != nil else { return }
      (analyzer, self.format, at) = (fresh, format, 0)
    }
    buffer.frameLength = buffer.frameCapacity
    samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    analyzer?.analyze(buffer, atAudioFramePosition: at)
    at += AVAudioFramePosition(samples.count)
  }
  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let sounds = result as? SNClassificationResult else { return }
    let speech = ["speech", "whispering", "shout", "yell"].compactMap { sounds.classification(forIdentifier: $0)?.confidence }.max() ?? 0
    let hushed = sounds.classification(forIdentifier: "whispering")?.confidence ?? 0
    lock.withLock { (looks, best, hush, whisper) = (looks + 1, max(best, speech), max(hush, hushed), max(whisper, hushed)) }
  }
}
