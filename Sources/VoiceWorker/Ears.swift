import AVFoundation
import CoreML
import FluidAudio
import Foundation
import Policy

/// Speech to text for an open microphone.
protocol Ears {
  func begin(names: [String]) async throws
  func hear(_ buffer: AVAudioPCMBuffer, quick: Bool) async throws -> (text: String, ended: Bool)
  func next() async throws -> String
  func finish() async throws -> String
  func reset() async
}

/// Reads the current sentence again every time more audio arrives, with a large model that
/// takes well under a tenth of a second. Each reading can fix earlier words.
final class Listener: Ears {
  private let folder: URL
  private var asr: AsrManager?
  private var names = [String]()
  private var samples = [Float]()
  /// Seconds of audio since listening began.
  private var clock = 0.0
  private var unread = 0
  /// How long the last reading took. Slow readings are spaced out, so sound never piles up.
  private var cost = 0.0
  private var reading = Reading()
  private var converter: AVAudioConverter?
  private static let rate = 16000.0
  private let format = AVAudioFormat(
    commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!

  static func ready(_ models: URL) -> Bool {
    ["Encoder.mlmodelc", "Decoder.mlmodelc", "parakeet_vocab.json"].allSatisfy {
      FileManager.default.fileExists(atPath: models.appendingPathComponent("parakeet-ultra/" + $0).path)
    }
  }
  init(_ models: URL) { folder = models.appendingPathComponent("parakeet-ultra") }

  func begin(names: [String]) async throws {
    if asr == nil {
      let models = try await AsrModels.load(from: folder, version: .ultra)
      asr = AsrManager(config: .default, models: models)
      // The first reading is slow, so do it before anyone talks.
      _ = try await read([Float](repeating: 0, count: 16000))
    }
    if names != self.names {
      self.names = names
      await asr?.setCustomVocabulary(names.map { CustomVocabularyTerm(text: $0) })
    }
    await reset()
  }
  private func read(_ audio: [Float]) async throws -> ASRResult? {
    guard let asr, audio.count >= 4800,
      let buffer = AVAudioPCMBuffer(
        pcmFormat: format, frameCapacity: AVAudioFrameCount(max(audio.count, 16000)))
    else { return nil }
    // Very short speech is read with silence after it.
    buffer.frameLength = buffer.frameCapacity
    let target = buffer.floatChannelData![0]
    target.update(repeating: 0, count: Int(buffer.frameLength))
    audio.withUnsafeBufferPointer { target.update(from: $0.baseAddress!, count: audio.count) }
    var state = try TdtDecoderState()
    do {
      return try await asr.transcribe(buffer, decoderState: &state)
    } catch {
      // The Neural Engine sometimes turns one reading away while another program keeps it busy.
      // Losing a whole dictation to that isn't worth it, so read the same sound once more.
      try await Task.sleep(for: .milliseconds(120))
      state = try TdtDecoderState()
      return try await asr.transcribe(buffer, decoderState: &state)
    }
  }
  /// Convert without a seam between chunks.
  private func convert(_ buffer: AVAudioPCMBuffer) throws -> [Float] {
    if buffer.format.sampleRate == Self.rate {
      return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
    if converter?.inputFormat != buffer.format {
      converter = AVAudioConverter(from: buffer.format, to: format)
    }
    let size = Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate + 64
    guard let converter,
      let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size))
    else { throw Failure.invalidAudio }
    var given = false
    var problem: NSError?
    converter.convert(to: out, error: &problem) { _, status in
      status.pointee = given ? .noDataNow : .haveData
      defer { given = true }
      return given ? nil : buffer
    }
    if let problem { throw problem }
    return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
  }

  func hear(_ buffer: AVAudioPCMBuffer, quick: Bool) async throws -> (text: String, ended: Bool) {
    let fresh = try convert(buffer)
    samples += fresh
    clock += Double(fresh.count) / Self.rate
    unread += fresh.count
    // Before a sentence counts as over, the newest sound is read too. It may hold another word.
    guard Double(unread) >= max(1500, cost * 2.5 * Self.rate) || reading.ended(at: clock, quick: quick)
    else { return (reading.all, false) }
    unread = 0
    if reading.isEmpty, samples.count > 40000 {
      // Nobody has spoken yet.
      samples.removeFirst(samples.count - 16000)
    }
    let start = ProcessInfo.processInfo.systemUptime
    let result = try await read(samples)
    cost = min(0.2, ProcessInfo.processInfo.systemUptime - start)
    let text = reading.read(result?.text ?? "", at: clock)
    if samples.count > 12 * 16000, let timings = result?.tokenTimings { trim(timings) }
    return (text, reading.ended(at: clock, quick: quick))
  }
  /// The model reads about 15 seconds at a time. Keep the words from the first part and let
  /// go of their audio.
  private func trim(_ timings: [TokenTiming]) {
    let limit = Double(samples.count) / Self.rate - 4
    var words = 0
    var cut: (words: Int, time: Double)?
    var end = 0.0
    for token in timings {
      if token.token.hasPrefix(" ") || token.token.hasPrefix("▁") {
        if words > 0, end < limit { cut = (words, (end + token.startTime) / 2) }
        words += 1
      } else if words == 0 {
        words = 1
      }
      end = token.endTime
    }
    guard let cut, cut.words > 0 else { return }
    samples.removeFirst(min(samples.count, Int(cut.time * Self.rate)))
    reading.keep(cut.words)
  }
  func next() async throws -> String {
    let text = reading.all
    // The pause that ended this sentence can hold the start of the next word.
    samples = Array(samples.suffix(4800))
    reading.clear()
    unread = 0
    return text
  }
  func finish() async throws -> String {
    if unread > 0 {
      _ = reading.read(try await read(samples + [Float](repeating: 0, count: 4800))?.text ?? "", at: clock)
    }
    defer { clear() }
    return reading.all
  }
  func reset() async { clear() }
  private func clear() {
    samples = []
    reading.clear()
    unread = 0
    clock = 0
    converter = nil
  }
}

/// The small model from earlier versions, for a Mac without the large one.
final class Small: Ears {
  private let folder: URL
  private var loaded = false
  private let recognizer: StreamingEouAsrManager
  init(_ models: URL) {
    folder = models.appendingPathComponent("eou/160ms")
    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    recognizer = StreamingEouAsrManager(
      configuration: config, chunkSize: .ms160, eouDebounceMs: 480)
  }
  func begin(names: [String]) async throws {
    if !loaded {
      try await recognizer.loadModels(from: folder)
      loaded = true
    }
    await recognizer.reset()
  }
  func hear(_ buffer: AVAudioPCMBuffer, quick: Bool) async throws -> (text: String, ended: Bool) {
    _ = try await recognizer.process(audioBuffer: buffer)
    return (await recognizer.getPartialTranscript(), await recognizer.eouDetected)
  }
  func next() async throws -> String {
    let text = await recognizer.getPartialTranscript()
    try await recognizer.rearm(keepTranscript: false)
    return text
  }
  func finish() async throws -> String {
    await recognizer.injectSilence(0.32)
    try await recognizer.processBufferedAudio()
    let result = try await recognizer.finish()
    await recognizer.reset()
    return result
  }
  func reset() async { if loaded { await recognizer.reset() } }
}
