import AVFoundation
import FluidAudio
import Foundation

/// Reads finished speech a second time with a more accurate model, Cohere Transcribe 2.0 Nano. It hears
/// whole sentences with what came before and after, so a pause to think no longer splits them. On this
/// Mac it takes about a quarter of a second, too slow for every new word but quick enough for the end.
actor Rereader {
  private let folder: URL
  private let pipeline = CoherePipeline()
  private var models: CoherePipeline.LoadedModels?

  init(_ models: URL) { folder = models.appendingPathComponent("cohere-nano/q8") }
  static func ready(_ models: URL) -> Bool {
    [
      "cohere_encoder_v3.mlmodelc", "cohere_decoder_cache_external_v5_int8.mlmodelc", "cohere_cross_kv.mlmodelc", "vocab.json",
    ].allSatisfy { FileManager.default.fileExists(atPath: models.appendingPathComponent("cohere-nano/q8/" + $0).path) }
  }
  /// The first use after an update takes a minute, so it happens before anyone waits for it.
  func warm() async throws {
    guard models == nil else { return }
    let loaded = try await CoherePipeline.loadModels(
      encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano, wordTimestamps: false)
    _ = try await pipeline.transcribeLong(audio: [Float](repeating: 0, count: 16000), models: loaded, language: .english)
    models = loaded
  }
  /// The words in this sound, 16000 samples a second. Nil until the model is ready.
  func read(_ samples: [Float]) async throws -> String? {
    guard let models else { return nil }
    // Nothing to hear. The model would make something up.
    guard samples.count >= 3200, samples.contains(where: { abs($0) > 0.001 }) else { return "" }
    func attempt() async throws -> String {
      try await pipeline.transcribeLong(audio: samples, models: models, language: .english, skipSilentWindows: true).text
    }
    do { return try await attempt() } catch {
      // The Neural Engine sometimes turns one reading away while another program keeps it busy.
      try await Task.sleep(for: .milliseconds(120))
      return try await attempt()
    }
  }
}

/// Changes sound to 16000 samples a second, without a seam between the pieces.
final class Resampler {
  private var converter: AVAudioConverter?
  private static let rate = 16000.0
  private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
  func reset() { converter = nil }
  func convert(_ buffer: AVAudioPCMBuffer) throws -> [Float] {
    if buffer.format.sampleRate == Self.rate {
      return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }
    if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
    let size = Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate + 64
    guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(size)) else { throw Failure.invalidAudio }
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
}

/// The sound of this sentence and of the ones just before it. It is in memory only, and gone when listening ends.
struct Tape {
  private var samples = [Float]()
  /// Where it begins, in seconds since listening began.
  private var start = 0.0
  private static let rate = 16000.0
  /// Ten minutes without a pause is more than anyone says.
  private static let most = 600 * 16000

  mutating func add(_ sound: [Float]) {
    samples += sound
    guard samples.count > Self.most else { return }
    let extra = samples.count - Self.most
    samples.removeFirst(extra)
    start += Double(extra) / Self.rate
  }
  /// Seconds since listening began.
  var end: Double { start + Double(samples.count) / Self.rate }
  private func place(_ seconds: Double) -> Int { min(max(Int((seconds - start) * Self.rate), 0), samples.count) }
  func sound(from begin: Double, until end: Double) -> [Float] { Array(samples[place(begin)..<max(place(begin), place(end))]) }
  /// The quietest moment in the last part before `end`. The next sentence may have begun already.
  func gap(before end: Double) -> Double {
    let last = place(end)
    let size = 1600
    var best = (level: Float.infinity, at: last)
    for from in stride(from: max(0, last - 9600), through: last - size, by: 400) {
      let level = samples[from..<(from + size)].reduce(0) { $0 + $1 * $1 }
      // The later one of two that are equally quiet.
      if level <= best.level { best = (level, from + size / 2) }
    }
    return start + Double(best.at) / Self.rate
  }
  /// What came before is done with.
  mutating func cut(at seconds: Double) {
    let count = place(seconds)
    samples.removeFirst(count)
    start += Double(count) / Self.rate
  }
  mutating func clear() { self = Tape() }
}
