import AVFoundation
import os

/// The microphone and the speaker of a call. Echo cancellation keeps Swoop from hearing itself.
final class CallAudio: @unchecked Sendable {
  private let queue = DispatchQueue(label: "swoop.audio", qos: .userInteractive)
  private var engine: AVAudioEngine?
  private var player: AVAudioPlayerNode?
  private var rate = 0.0
  private var changes: (any NSObjectProtocol)?
  private let muted = OSAllocatedUnfairLock(initialState: false)
  private let level = OSAllocatedUnfairLock(initialState: Float(0))
  private let onSound: @Sendable (Data) -> Void

  init(onSound: @escaping @Sendable (Data) -> Void) { self.onSound = onSound }
  deinit { if let changes { NotificationCenter.default.removeObserver(changes) } }

  /// From 0 to 1, for the picture of the voice.
  var loudness: Double {
    let level = Double(level.withLock { $0 })
    return level > 0 ? min(1, max(0, (20 * log10(level) + 52) / 40)) : 0
  }
  var isMuted: Bool {
    get { muted.withLock { $0 } }
    set { muted.withLock { $0 = newValue } }
  }

  static func prepare() throws {
    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP, .defaultToSpeaker])
    try session.setPreferredIOBufferDuration(0.02)
  }
  func start() throws {
    try queue.sync { try open() }
  }
  func stop() {
    queue.sync { close() }
    level.withLock { $0 = 0 }
  }

  private func open() throws {
    close()
    #if DEBUG && targetEnvironment(simulator)
      if TestCall.isOn { return TestCall.begin(muted: { [muted] in muted.withLock { $0 } }, level: { [level] new in level.withLock { $0 = new } }, onSound) }
    #endif
    let engine = AVAudioEngine()
    let input = engine.inputNode
    #if !targetEnvironment(simulator)
      try input.setVoiceProcessingEnabled(true)
      input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
    #endif
    let player = AVAudioPlayerNode()
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw Trouble(String(localized: "No microphone is available.")) }
    let ears = Ears(from: format)
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) {
      [muted, level, onSound] buffer, _ in
      // Muted, the Mac hears silence, so it knows the sentence has ended.
      let samples = ears.hear(buffer, silent: muted.withLock { $0 })
      guard !samples.isEmpty else { return }
      let loud = (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
      level.withLock { $0 = loud }
      onSound(Sound.data(samples))
    }
    // AirPods that go in or out stop the engine.
    changes = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self, queue] _ in
      queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
        guard let self, self.engine != nil else { return }
        try? self.open()
      }
    }
    engine.prepare()
    try engine.start()
    player.play()
    (self.engine, self.player, rate) = (engine, player, 24_000)
  }
  private func close() {
    #if DEBUG && targetEnvironment(simulator)
      TestCall.end()
    #endif
    if let changes { NotificationCenter.default.removeObserver(changes) }
    changes = nil
    engine?.inputNode.removeTap(onBus: 0)
    player?.stop()
    engine?.stop()
    (engine, player) = (nil, nil)
  }

  func play(_ pcm: Data, rate: Double) {
    #if DEBUG && targetEnvironment(simulator)
      TestCall.note("speech \(String(format: "%.2f", Double(pcm.count) / 2 / rate)) s")
    #endif
    queue.async { [self] in
      guard let engine, let player, engine.isRunning, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
      if rate != self.rate {
        engine.disconnectNodeOutput(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        self.rate = rate
      }
      let samples = Sound.floats(pcm)
      guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
        let out = buffer.floatChannelData?[0]
      else { return }
      samples.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: $0.count) }
      buffer.frameLength = buffer.frameCapacity
      player.scheduleBuffer(buffer)
      if !player.isPlaying { player.play() }
    }
  }
  func hush() {
    #if DEBUG && targetEnvironment(simulator)
      TestCall.note("hush")
    #endif
    queue.async { [self] in
      player?.stop()
      if engine?.isRunning == true { player?.play() }
    }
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
  func hear(_ buffer: AVAudioPCMBuffer, silent: Bool) -> [Float] {
    guard let converter, buffer.frameLength > 0, let from = buffer.floatChannelData?[0],
      let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength), let to = first.floatChannelData?[0],
      let out = AVAudioPCMBuffer(
        pcmFormat: wanted, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * wanted.sampleRate / mono.sampleRate) + 64)
    else { return [] }
    first.frameLength = buffer.frameLength
    if silent { to.update(repeating: 0, count: Int(buffer.frameLength)) } else { to.update(from: from, count: Int(buffer.frameLength)) }
    nonisolated(unsafe) var next: AVAudioPCMBuffer? = first
    converter.convert(to: out, error: nil) { _, status in
      defer { next = nil }
      status.pointee = next == nil ? .noDataNow : .haveData
      return next
    }
    return out.floatChannelData.map { Array(UnsafeBufferPointer(start: $0[0], count: Int(out.frameLength))) } ?? []
  }
}
