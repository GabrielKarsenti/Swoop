import AVFoundation
import Policy
import SoundAnalysis

/// What Swoop listens through. Only the voice of the person at the microphone comes out as sound;
/// the rest of the room comes out as silence. Everything happens on this Mac.
@MainActor
final class NearVoice {
  private var gate: VoiceGate
  private let sounds = SoundCheck()
  private let source: String
  /// Levels are kept without the input volume, so turning that up or down changes nothing.
  private let gain: Float
  private let preferences: UserDefaults
  init(_ microphone: Microphone, _ preferences: UserDefaults) {
    source = microphone.source
    gain = microphone.gain
    self.preferences = preferences
    gate = VoiceGate(usual: Self.levels(preferences)[source].map { $0 + microphone.gain })
  }
  private static func levels(_ preferences: UserDefaults) -> [String: Float] {
    preferences.dictionary(forKey: "voiceLevels")?.compactMapValues { ($0 as? NSNumber)?.floatValue } ?? [:]
  }
  /// What the speech model should hear now. `talking` means a sentence has begun.
  func hear(_ chunk: Microphone.Chunk, talking: Bool) -> [Microphone.Chunk] {
    sounds.hear(chunk)
    return gate.hear(chunk.samples, rate: chunk.rate, talking: talking).map { Microphone.Chunk($0, rate: chunk.rate) }
  }
  /// How high the wave goes.
  var swing: Float { Float(gate.swing) }
  /// Somebody spoke in this sentence. The speech model can make up a word, often a “thank you” in
  /// some language, from a noise.
  var isReal: Bool { gate.isReal && sounds.mayBeSpeech }
  func next() {
    gate.next()
    sounds.next()
  }
  /// The end. `gently` takes a quiet voice after all when there was no other.
  func finish(gently: Bool, rate: Double) async -> [Microphone.Chunk] {
    await sounds.finish()
    return gate.finish(gently: gently, whispered: sounds.whispered).map { Microphone.Chunk($0, rate: rate) }
  }
  /// Those words were the person's own, so this is how loud they are here.
  func learn() {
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
  /// Of everything so far.
  private var whisper = 0.0

  /// A whisper is as quiet as a TV across the room, but it sounds different.
  var whispered: Bool { lock.withLock { whisper > 0.4 } }
  /// Only a clear no counts. Until enough was heard, it may be speech.
  var mayBeSpeech: Bool { lock.withLock { looks < 3 || best > 0.15 } }
  func next() { lock.withLock { (looks, best) = (0, 0) } }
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
    lock.withLock { (looks, best, whisper) = (looks + 1, max(best, speech), max(whisper, hushed)) }
  }
}
