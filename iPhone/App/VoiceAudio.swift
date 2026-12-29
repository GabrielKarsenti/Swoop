import AVFoundation
import os

/// The microphone while they talk, and the speaker for what Swoop answers. Never both at once, so
/// Swoop can't talk into what they say, and the microphone is off as soon as they are done.
final class VoiceAudio: @unchecked Sendable {
  private enum Use { case nothing, listening, speaking }
  private let queue = DispatchQueue(label: "swoop.audio", qos: .userInteractive)
  private var use = Use.nothing
  private var engine: AVAudioEngine?
  private var player: AVAudioPlayerNode?
  private var rate = 0.0
  private var changes: (any NSObjectProtocol)?
  private var pauses: (any NSObjectProtocol)?
  /// Set once, before anything is used.
  var onSound: @Sendable (Data) -> Void = { _ in }
  var onPause: @Sendable (Bool) -> Void = { _ in }
  /// One piece was said, or never will be.
  var onPlayed: @Sendable () -> Void = {}

  init() {
    pauses = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
      let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init) == .began
      self?.queue.async { [weak self] in
        guard let self, use != .nothing else { return }
        if !began { reopen() } else if use == .listening { onPause(true) } else { shut() }
      }
    }
  }
  deinit { for one in [changes, pauses].compactMap({ $0 }) { NotificationCenter.default.removeObserver(one) } }

  func listen() async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, any Error>) in
      queue.async { [self] in
        shut()
        do {
          let session = AVAudioSession.sharedInstance()
          try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
          try session.setPreferredIOBufferDuration(0.02)
          try session.setActive(true)
          use = .listening
          try openMicrophone()
          done.resume()
        } catch {
          shut()
          done.resume(throwing: error)
        }
      }
    }
  }
  /// After a phone call, or when the app comes back and iOS never said that it was over.
  func resume() {
    queue.async { [self] in if use == .listening, engine?.isRunning == false { reopen() } }
  }
  func close() {
    queue.async { [self] in shut() }
  }
  func play(_ pcm: Data, rate: Double) {
    #if DEBUG && targetEnvironment(simulator)
      TestTalk.note("speech \(String(format: "%.2f", Double(pcm.count) / 2 / rate)) s")
    #endif
    queue.async { [self] in
      let samples = Sound.floats(pcm)
      guard use != .listening, !samples.isEmpty, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)), let out = buffer.floatChannelData?[0],
        (try? openSpeaker()) != nil, let engine, let player
      else { return onPlayed() }
      if rate != self.rate {
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        self.rate = rate
      }
      samples.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: $0.count) }
      buffer.frameLength = buffer.frameCapacity
      player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [onPlayed] _ in onPlayed() }
      if !player.isPlaying { player.play() }
    }
  }
  func hush() {
    #if DEBUG && targetEnvironment(simulator)
      TestTalk.note("hush")
    #endif
    queue.async { [self] in if use == .speaking { player?.stop() } }
  }

  private func openMicrophone() throws {
    drop()
    #if DEBUG && targetEnvironment(simulator)
      if TestTalk.isOn { return TestTalk.begin(onSound) }
    #endif
    let engine = AVAudioEngine()
    let input = engine.inputNode
    #if !targetEnvironment(simulator)
      try input.setVoiceProcessingEnabled(true)
      input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
    #endif
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw Trouble(String(localized: "No microphone is available.")) }
    let ears = Ears(from: format)
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { [onSound] buffer, _ in
      let samples = ears.hear(buffer)
      if !samples.isEmpty { onSound(Sound.data(samples)) }
    }
    try run(engine)
  }
  private func openSpeaker() throws {
    guard use != .speaking || engine?.isRunning != true else { return }
    drop()
    use = .speaking
    let session = AVAudioSession.sharedInstance()
    // Music gets quieter for as long as Swoop talks.
    try session.setCategory(.playback, mode: .voicePrompt, options: .duckOthers)
    try session.setActive(true)
    let (engine, player) = (AVAudioEngine(), AVAudioPlayerNode())
    engine.attach(player)
    rate = 24_000
    engine.connect(player, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    self.player = player
    try run(engine)
  }
  private func run(_ engine: AVAudioEngine) throws {
    // AirPods that go in or out stop the engine.
    changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, queue] _ in
      queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
        guard let self, self.engine != nil else { return }
        reopen()
      }
    }
    self.engine = engine
    engine.prepare()
    try engine.start()
  }
  private func reopen() {
    guard use == .listening else { return drop() }
    try? AVAudioSession.sharedInstance().setActive(true)
    onPause((try? openMicrophone()) == nil)
  }
  private func shut() {
    drop()
    guard use != .nothing else { return }
    use = .nothing
    // Their music goes on.
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  private func drop() {
    #if DEBUG && targetEnvironment(simulator)
      TestTalk.end()
    #endif
    if let changes { NotificationCenter.default.removeObserver(changes) }
    changes = nil
    if use == .listening { engine?.inputNode.removeTap(onBus: 0) }
    player?.stop()
    engine?.stop()
    (engine, player) = (nil, nil)
  }
}

/// Turns what the microphone gives into what the Mac wants to hear.
private final class Ears: @unchecked Sendable {
  private let mono: AVAudioFormat
  private let wanted = AVAudioFormat(standardFormatWithSampleRate: Sound.microphoneRate, channels: 1)!
  private let converter: AVAudioConverter?
  init(from format: AVAudioFormat) {
    // Voice processing can hand over several channels. The first is the clean one.
    mono = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 1)!
    converter = AVAudioConverter(from: mono, to: wanted)
  }
  func hear(_ buffer: AVAudioPCMBuffer) -> [Float] {
    guard let converter, buffer.frameLength > 0, let from = buffer.floatChannelData?[0],
      let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let to = first.floatChannelData?[0],
      let out = AVAudioPCMBuffer(
        pcmFormat: wanted, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * wanted.sampleRate / mono.sampleRate) + 64)
    else { return [] }
    first.frameLength = buffer.frameLength
    to.update(from: from, count: Int(buffer.frameLength))
    nonisolated(unsafe) var next: AVAudioPCMBuffer? = first
    converter.convert(to: out, error: nil) { _, status in
      defer { next = nil }
      status.pointee = next == nil ? .noDataNow : .haveData
      return next
    }
    return out.floatChannelData.map { Array(UnsafeBufferPointer(start: $0[0], count: Int(out.frameLength))) } ?? []
  }
}
