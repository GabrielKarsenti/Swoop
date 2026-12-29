import Foundation
import Testing

@testable import Policy

/// Sound as the speech models get it, 16000 samples a second. A “voice” here is a hum with overtones that comes and goes.
@Suite struct VoicedTests {
  private func gain(_ db: Double) -> Float { Float(pow(10, db / 20)) }
  private func room(_ seconds: Double, _ db: Double) -> [Float] {
    var seed: UInt64 = 7
    return (0..<Int(seconds * 16000)).map { _ in
      seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return (Float(seed >> 40) / Float(1 << 24) - 0.5) * 3.46 * gain(db)
    }
  }
  private func voice(_ seconds: Double, _ db: Double) -> [Float] {
    (0..<Int(seconds * 16000)).map { at in
      let t = Double(at) / 16000
      let wave = sin(2 * .pi * 180 * t) + 0.6 * sin(2 * .pi * 540 * t) + 0.3 * sin(2 * .pi * 1260 * t)
      return Float(wave * (0.6 + 0.4 * sin(2 * .pi * 4 * t))) * gain(db)
    }
  }
  /// The voice said over the room.
  private func mix(_ a: [Float], _ db: Double) -> [Float] { zip(a, room(Double(a.count) / 16000, db)).map { $0 + $1 } }
  private func heard(_ parts: [Float]..., after: Double) -> Double {
    var voiced = Voiced()
    let all = parts.flatMap { $0 }
    // In uneven pieces, like the microphone's.
    for at in stride(from: 0, to: all.count, by: 1500) { voiced.hear(Array(all[at..<min(at + 1500, all.count)])) }
    return voiced.seconds(from: 0, after: after, until: Double(all.count) / 16000)
  }

  @Test func aPauseWithOnlyTheRoomInItHasNoVoice() {
    for db in [-70.0, -58, -46, -40] { #expect(heard(mix(voice(1, -20), db), room(0.8, db), after: 1.05) == 0, "\(db)") }
    #expect(heard(mix(voice(1, -20), -58), [Float](repeating: 0, count: 32000), after: 1.05) == 0)
    // The gate closes: the room first, then nothing at all.
    #expect(heard(mix(voice(1, -20), -46), room(0.8, -46), [Float](repeating: 0, count: 8000), after: 1.05) == 0)
  }
  @Test func aShortAnswerCounts() {
    for db in [-20.0, -30, -38] { #expect(heard(mix(voice(1, -20), -58), room(0.5, -58), mix(voice(0.25, db), -58), room(0.3, -58), after: 1.05) >= 0.1, "\(db)") }
    #expect(heard(mix(voice(1, -20), -44), room(0.5, -44), mix(voice(0.25, -26), -44), after: 1.05) >= 0.1)
  }
  @Test func aClickIsTooShort() {
    #expect(heard(mix(voice(1, -20), -58), room(0.4, -58), voice(0.03, -16), room(0.4, -58), after: 1.05) < 0.1)
  }
  @Test func theFirstSentenceCanBeSoft() {
    #expect(heard(room(0.5, -70), mix(voice(0.4, -50), -70), after: 0) >= 0.1)
    // There is nothing yet to compare it with, so the models decide.
    #expect(heard(mix(voice(1, -30), -60), after: 0) > 0.5)
  }
  @Test func nothingAtAll() {
    #expect(heard([], after: 0) == 0)
    #expect(heard([Float](repeating: 0, count: 16000), after: 0) == 0)
  }
}
