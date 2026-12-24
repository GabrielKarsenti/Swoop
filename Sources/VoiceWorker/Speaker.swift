import AVFoundation
import CoreML
import FluidAudio
import Foundation

/// Turns the sentence being said into 192 numbers that say whose voice it is. The words can't be
/// read back from them.
actor Speaker {
  private let folder: URL
  private var embedder: CampPlusEmbedder?
  private var pieces = [AVAudioPCMBuffer]()
  private var length = 0.0
  private static let rate = 16000.0
  /// More than this says nothing new.
  private static let most = 8.0

  init(_ models: URL) { folder = models.appendingPathComponent("campplus") }
  static func ready(_ models: URL) -> Bool {
    CampPlusModels.modelsExist(at: models.appendingPathComponent("campplus"))
  }
  /// The first use is slow, so do it before anyone talks.
  func warm() async throws { if embedder == nil { _ = try await model().embed(audio: [Float](repeating: 0.001, count: 32000)) } }
  private func model() throws -> CampPlusEmbedder {
    if let embedder { return embedder }
    // Small enough for the processor. On the graphics chip it would need to write outside the
    // folders this helper may use.
    let config = MLModelConfiguration()
    config.computeUnits = .cpuOnly
    func load(_ name: String) throws -> MLModel {
      try MLModel(contentsOf: folder.appendingPathComponent(name), configuration: config)
    }
    let made = CampPlusEmbedder(
      models: CampPlusModels(preprocessor: try load(ModelNames.CampPlus.preprocessorFile), model: try load(ModelNames.CampPlus.modelFile)))
    embedder = made
    return made
  }

  func next() { (pieces, length) = ([], 0) }
  func hear(_ buffer: AVAudioPCMBuffer) {
    let count = Int(buffer.frameLength)
    // What was held back arrives as silence.
    guard let data = buffer.floatChannelData?[0], (0..<count).contains(where: { data[$0] != 0 }) else { return }
    pieces.append(buffer)
    length += Double(count) / buffer.format.sampleRate
    while length > Self.most, let old = pieces.first {
      length -= Double(old.frameLength) / old.format.sampleRate
      pieces.removeFirst()
    }
  }
  /// Nil when nobody talked for long enough to have a voice.
  func tell() async throws -> (voice: [Float], seconds: Double)? {
    let talking = Self.spoken(try Self.joined(pieces))
    // The model takes a third of a second or more.
    guard talking.count >= 5600 else { return nil }
    let voice = try await model().embed(audio: talking)
    guard voice.count == Self.common.count else { return nil }
    return (zip(voice, Self.common).map { $0 - $1 }, Double(talking.count) / Self.rate)
  }
  /// Leaves out the pauses. They only say what the room sounds like.
  private static func spoken(_ samples: [Float]) -> [Float] {
    let size = Int(rate / 50)
    let levels = stride(from: 0, to: samples.count - samples.count % size, by: size).map { start in
      10 * log10(max(samples[start..<(start + size)].reduce(0) { $0 + $1 * $1 } / Float(size), 1e-9))
    }
    guard !levels.isEmpty else { return [] }
    let limit = levels.sorted()[levels.count * 95 / 100] - 22
    return levels.indices.flatMap { i in
      levels[max(0, i - 3)...min(levels.count - 1, i + 3)].contains { $0 > limit } ? samples[(i * size)..<((i + 1) * size)] : []
    }
  }
  private static func joined(_ pieces: [AVAudioPCMBuffer]) throws -> [Float] {
    guard let format = pieces.first?.format else { return [] }
    let all = pieces.filter { $0.format == format }.flatMap { UnsafeBufferPointer(start: $0.floatChannelData![0], count: Int($0.frameLength)) }
    guard format.sampleRate != rate else { return all }
    guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
      let converter = AVAudioConverter(from: format, to: target),
      let sound = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(all.count)),
      let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(all.count) * rate / format.sampleRate + 64))
    else { throw Failure.invalidAudio }
    sound.frameLength = sound.frameCapacity
    all.withUnsafeBufferPointer { sound.floatChannelData![0].update(from: $0.baseAddress!, count: all.count) }
    var given = false
    var problem: NSError?
    converter.convert(to: out, error: &problem) { _, status in
      status.pointee = given ? .endOfStream : .haveData
      defer { given = true }
      return given ? nil : sound
    }
    if let problem { throw problem }
    return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
  }
  /// What voices have in common, taken from 24 of the voices that come with macOS. Without it,
  /// two people sound far more different from each other.
  private static let common: [Float] = [
    -0.088, 0.065, 0.039, 0.064, 0.007, -0.002, -0.007, 0.031, 0.008, 0.072, -0.020, 0.008,
    0.037, -0.039, 0.021, -0.034, 0.106, 0.012, 0.022, -0.012, -0.011, -0.009, -0.055, -0.022,
    -0.031, 0.006, -0.097, 0.056, -0.043, 0.012, -0.075, -0.078, 0.012, -0.045, 0.021, -0.133,
    -0.065, -0.026, -0.001, -0.034, 0.001, -0.044, -0.017, 0.066, -0.009, -0.070, 0.040, -0.006,
    0.015, 0.027, -0.003, -0.057, 0.091, 0.005, 0.044, 0.020, 0.076, -0.009, 0.004, 0.003,
    -0.099, -0.027, -0.014, -0.050, -0.026, 0.051, -0.004, -0.028, -0.011, 0.015, -0.041, 0.014,
    -0.031, 0.084, -0.066, -0.039, -0.040, -0.078, 0.061, 0.086, 0.012, -0.055, -0.002, -0.019,
    -0.002, -0.017, 0.018, -0.031, -0.048, -0.004, -0.030, 0.137, -0.001, 0.033, -0.026, -0.032,
    -0.052, -0.031, 0.015, 0.026, 0.017, -0.020, -0.013, 0.074, 0.012, -0.049, 0.014, 0.097,
    -0.005, 0.034, -0.074, -0.012, -0.047, -0.079, 0.046, 0.070, -0.107, -0.026, -0.107, 0.064,
    0.025, -0.109, 0.001, -0.025, -0.048, -0.066, 0.006, -0.057, -0.026, -0.074, -0.081, 0.031,
    -0.028, 0.058, -0.008, 0.048, 0.060, -0.095, 0.007, -0.026, 0.045, -0.011, -0.056, -0.027,
    0.017, 0.022, 0.055, 0.084, -0.038, -0.070, -0.094, -0.070, 0.072, 0.049, -0.022, -0.050,
    -0.013, -0.039, 0.011, -0.051, -0.048, 0.048, 0.034, -0.090, 0.033, 0.090, -0.059, -0.091,
    -0.032, -0.027, -0.034, -0.065, 0.034, -0.094, -0.011, 0.035, -0.033, -0.036, 0.003, -0.062,
    -0.038, -0.034, 0.033, 0.051, -0.103, 0.052, -0.042, 0.005, -0.017, -0.026, 0.006, 0.070,
  ]
}
