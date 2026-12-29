import AVFoundation
import AudioToolbox
import Policy

/// The microphone and the speaker of a call on this Mac. Echo cancellation keeps Swoop from hearing itself, so the
/// microphone can stay open while it talks. The iPhone app has its own, because the two systems differ in how
/// they choose a microphone. Opening takes a moment, so nothing here ever makes the main thread wait.
final class CallSound: @unchecked Sendable {
  private let queue = DispatchQueue(label: "swoop.call", qos: .userInteractive)
  private let prefersMac: Bool
  private var loudness: Double
  private let onSound: @Sendable ([Float]) -> Void
  private let onTrouble: @Sendable (String) -> Void
  private var engine: AVAudioEngine?
  /// Plays the answers. The same engine as the microphone's, except with headphones.
  private var speaker: AVAudioEngine?
  private var player: AVAudioPlayerNode?
  private var rate = 0.0
  private var changes = [any NSObjectProtocol]()
  private var isOver = false
  private var turn = 0
  /// Tries in a row that brought no sound.
  private var silent = 0
  private let lock = NSLock()
  private var heard = false

  /// `onSound` gets 16 kHz mono, and `onTrouble` why there is none. Both come from other threads.
  init(prefersMac: Bool, loudness: Double, onSound: @escaping @Sendable ([Float]) -> Void, onTrouble: @escaping @Sendable (String) -> Void) {
    (self.prefersMac, self.loudness, self.onSound, self.onTrouble) = (prefersMac, loudness, onSound, onTrouble)
  }
  func start() {
    #if LAB
      if let lab = Self.lab { return lab.begin(onSound) }
    #endif
    queue.async { self.begin() }
  }
  /// The microphone is off once this returns to the queue. No sound arrives after it.
  func stop() {
    #if LAB
      if let lab = Self.lab { return lab.end() }
    #endif
    queue.async {
      self.isOver = true
      self.close()
    }
  }

  private func begin() {
    guard !isOver else { return }
    close()
    do {
      try open()
      let mine = turn
      // Now and then an engine starts and stays silent.
      queue.asyncAfter(deadline: .now() + 2) { [weak self] in
        guard let self, !self.isOver, self.turn == mine else { return }
        if self.lock.withLock({ self.heard }) { return self.silent = 0 }
        self.again("No sound comes from the microphone.")
      }
    } catch {
      close()
      again((error as? Problem)?.localizedDescription ?? "The microphone didn’t turn on.")
    }
  }
  private func again(_ trouble: String) {
    silent += 1
    guard silent < 3 else {
      isOver = true
      close()
      return onTrouble(trouble)
    }
    let mine = turn
    queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
      if let self, self.turn == mine { self.begin() }
    }
  }
  private func open() throws {
    let engine = AVAudioEngine()
    let input = engine.inputNode
    // Bluetooth headphones keep their good sound while this Mac's own microphone listens. macOS can't cancel echo
    // across the two, and with headphones there is none, so each gets its own engine.
    let split = prefersMac && Microphone.hasHeadphones ? Microphone.macMic : nil
    let speaker = split == nil ? engine : AVAudioEngine()
    if var mac = split {
      guard let unit = input.audioUnit,
        AudioUnitSetProperty(
          unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &mac, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr
      else { throw Problem("This Mac’s microphone didn’t turn on.") }
    } else {
      try input.setVoiceProcessingEnabled(true)
      // Music goes on as loud as it was.
      input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
    }
    let player = AVAudioPlayerNode()
    speaker.attach(player)
    speaker.connect(player, to: speaker.mainMixerNode, format: AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1))
    // Only what Swoop says. The microphone doesn't go through this mixer.
    speaker.mainMixerNode.outputVolume = Float(loudness)
    let format = input.outputFormat(forBus: 0)
    guard format.sampleRate > 0, format.channelCount > 0 else { throw Problem("Choose a microphone in System Settings → Sound.") }
    let ears = Ears(from: format)
    lock.withLock { heard = false }
    let mine = turn
    input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { [weak self, onSound] buffer, _ in
      let samples = ears.hear(buffer)
      guard !samples.isEmpty else { return }
      self?.lock.withLock { self?.heard = true }
      onSound(samples)
    }
    // Headphones that come or go stop the engine.
    changes = (split == nil ? [engine] : [engine, speaker]).map { one in
      NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: one, queue: nil) { [weak self, queue] _ in
        queue.asyncAfter(deadline: .now() + 0.3) { [weak self] in
          if let self, self.turn == mine { self.begin() }
        }
      }
    }
    (self.engine, self.speaker, self.player, rate) = (engine, speaker, player, 24_000)
    engine.prepare()
    try engine.start()
    if split != nil {
      speaker.prepare()
      try speaker.start()
    }
    player.play()
  }
  private func close() {
    turn += 1
    changes.forEach { NotificationCenter.default.removeObserver($0) }
    changes = []
    engine?.inputNode.removeTap(onBus: 0)
    player?.stop()
    engine?.stop()
    speaker?.stop()
    (engine, speaker, player) = (nil, nil, nil)
  }

  func play(_ pcm: Data, rate: Double) {
    #if LAB
      if let lab = Self.lab { return lab.play(Double(pcm.count) / 2 / rate) }
    #endif
    queue.async { [self] in
      guard let speaker, let player, speaker.isRunning, let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else { return }
      if rate != self.rate {
        speaker.disconnectNodeOutput(player)
        speaker.connect(player, to: speaker.mainMixerNode, format: format)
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
  func setLoudness(_ new: Double) {
    queue.async { [self] in
      loudness = new
      speaker?.mainMixerNode.outputVolume = Float(new)
    }
  }
  func hush() {
    #if LAB
      if let lab = Self.lab { return lab.hush() }
    #endif
    queue.async { [self] in
      player?.stop()
      if speaker?.isRunning == true { player?.play() }
    }
  }
}

#if LAB
  extension CallSound {
    nonisolated(unsafe) static var lab: Pretend?
    /// Stands in for the microphone and the speaker. It hears what it is given and plays nothing.
    final class Pretend: @unchecked Sendable {
      private let lock = NSLock()
      private var line = [Float]()
      private var pump: Task<Void, Never>?
      private(set) var played = [Double]()
      private(set) var hushes = 0
      var isOpen: Bool { lock.withLock { pump != nil } }
      func begin(_ onSound: @escaping @Sendable ([Float]) -> Void) {
        lock.withLock {
          pump = Task {
            while !Task.isCancelled {
              let part = self.lock.withLock {
                let now = Array(self.line.prefix(1600))
                self.line.removeFirst(now.count)
                return now + [Float](repeating: 0.0001, count: 1600 - now.count)
              }
              onSound(part)
              try? await Task.sleep(for: .milliseconds(100))
            }
          }
        }
      }
      func end() { lock.withLock { pump?.cancel(); pump = nil; line = [] } }
      func play(_ seconds: Double) { lock.withLock { played.append(seconds) } }
      func hush() { lock.withLock { hushes += 1 } }
      /// Over when the last word was said. The words come at 24 kHz.
      func say(_ samples: [Float]) async {
        let slow = Swift.stride(from: 0.0, to: Double(max(samples.count - 1, 0)), by: 1.5).map { at in
          let n = Int(at), part = Float(at - Double(n))
          return samples[n] * (1 - part) + samples[n + 1] * part
        }
        lock.withLock { line += slow }
        while lock.withLock({ !line.isEmpty && pump != nil }) { try? await Task.sleep(for: .milliseconds(50)) }
      }
    }
  }
#endif

/// Turns what the microphone gives into 16 kHz mono.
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
    var next: AVAudioPCMBuffer? = first
    converter.convert(to: out, error: nil) { _, status in
      defer { next = nil }
      status.pointee = next == nil ? .noDataNow : .haveData
      return next
    }
    return out.floatChannelData.map { Array(UnsafeBufferPointer(start: $0[0], count: Int(out.frameLength))) } ?? []
  }
}
