import Foundation
import Policy
import Testing

/// Sound made here: a hum with syllables for a voice, and noise for a room.
private struct Room {
  var gate: VoiceGate
  let rate = 16000.0
  var clock = 0
  var seed: UInt64 = 7
  init(usual: Float? = -28, isFar: Bool = false) { gate = VoiceGate(usual: usual, isFar: isFar) }
  mutating func noise() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max)
  }
  /// Plays `seconds` and gives back the share of it that reached the speech model as sound.
  @discardableResult
  mutating func play(_ seconds: Double, voice: Float? = nil, room: Float = -66, clicks: Float? = nil, talking: Bool = false) -> Double {
    let size = 1920
    var through = 0, total = 0
    for _ in 0..<Int((seconds * rate / Double(size)).rounded(.up)) {
      var piece = [Float]()
      for _ in 0..<size {
        let t = Double(clock) / rate
        var x = noise() * pow(10, room / 20) * 1.73
        if let voice {
          let syllable = max(0, sin(t * 2 * .pi * 4) + 0.35)
          x += Float((sin(t * 2 * .pi * 220) + 0.6 * sin(t * 2 * .pi * 700)) * syllable) * pow(10, voice / 20)
        }
        if let clicks, Int(t * 1000) % 180 < 14 { x += noise() * pow(10, clicks / 20) * 1.73 }
        piece.append(x)
        clock += 1
      }
      total += 1
      for heard in gate.hear(piece, rate: rate, talking: talking) where heard.contains(where: { $0 != 0 }) { through += 1 }
    }
    return Double(through) / Double(total)
  }
}

@Test func onlyTheVoiceComesThrough() {
  var room = Room()
  #expect(room.play(4) == 0 && room.gate.swing == 0 && !room.gate.isReal)
  #expect(room.play(2, voice: -28) > 0.9 && room.gate.isReal && room.gate.swing > 0.25)
  // After the words it closes again, and the next sentence starts from nothing.
  room.play(1)
  room.gate.next()
  #expect(room.play(3) == 0 && !room.gate.isReal && room.gate.swing == 0)
  // One short word is enough.
  room.play(0.4, voice: -28)
  #expect(room.gate.isReal)
}

@Test func aFanAndAKeyboardStaySilent() {
  for level: Float in [-60, -50, -42] {
    var room = Room()
    #expect(room.play(12, room: level) == 0, "a fan at \(level)")
    // Talking over it still works.
    #expect(room.play(2, voice: -26, room: level) > 0.8, "over a fan at \(level)")
  }
  var keys = Room()
  #expect(keys.play(10, clicks: -34) == 0 && !keys.gate.isReal && keys.gate.swing == 0)
}

@Test func someoneFurtherAwayIsLeftOut() {
  var room = Room()
  #expect(room.play(8, voice: -46) == 0 && !room.gate.isReal)
  // The person themself on a quiet day still counts.
  #expect(room.play(3, voice: -34) > 0.8 && room.gate.isReal)
  // And it doesn't forget how loud they are because of somebody else.
  var same = Room()
  same.play(3, voice: -28)
  same.play(6, voice: -47)
  #expect(abs((same.gate.learned ?? 0) + 28) < 5)
}

@Test func aLoudMomentAcrossTheRoomIsNoSentence() {
  var room = Room()
  room.play(2, voice: -26)
  room.play(1)
  #expect(room.gate.isReal)
  room.gate.next()
  // It gets past the gate for a moment, and still doesn't count as the person's words.
  room.play(2, voice: -37)
  #expect(!room.gate.isReal)
  room.play(1)
  room.gate.next()
  room.play(2, voice: -31)
  #expect(room.gate.isReal)
}

@Test func theRoomDoesNotTeachTheUsualVoice() {
  var room = Room()
  room.play(2, voice: -26)
  room.play(1)
  room.gate.next()
  let own = room.gate.learned ?? 0
  // Somebody else goes on for much longer.
  for _ in 0..<4 {
    room.play(4, voice: -35)
    room.play(1)
    room.gate.next()
  }
  #expect(abs((room.gate.learned ?? 0) - own) < 1)
}

@Test func whoeverTalksRightAwayIsHeard() {
  for usual: Float? in [-28, nil] {
    var room = Room(usual: usual)
    #expect(room.play(1, voice: -28, room: -52) > 0.7, "usual \(String(describing: usual))")
    #expect(room.gate.isReal)
  }
}

@Test func aMurmurCountsWhenNothingElseWasSaid() {
  var room = Room()
  let far = Float(-46), soft = Float(-39)
  room.play(2, voice: soft)
  #expect(!room.gate.isReal)
  #expect(!room.gate.finish(gently: true).isEmpty && room.gate.isReal)
  #expect(abs((room.gate.learned ?? 0) + 28) < 2)
  // As quiet as a TV across the room, it has to be a whisper. The usual voice stays as it was.
  var tv = Room()
  tv.play(2, voice: far)
  #expect(tv.gate.finish(gently: true).isEmpty && !tv.gate.isReal)
  var whisper = Room()
  whisper.play(2, voice: far)
  #expect(!whisper.gate.finish(gently: true, whispered: true).isEmpty && whisper.gate.isReal && whisper.gate.learned == -28)
  // Not hands-free, where it may be somebody else, and not after real words.
  var other = Room()
  other.play(2, voice: -46)
  #expect(other.gate.finish().isEmpty && !other.gate.isReal)
  var after = Room()
  after.play(1, voice: -28)
  after.play(2, voice: -46)
  #expect(after.gate.finish(gently: true).isEmpty)
}

@Test func aSentenceStillGetsItsSilence() {
  // The speech model ends a sentence when it hears a pause, so the pause has to reach it.
  var room = Room()
  room.play(1.5, voice: -28)
  var silent = 0
  for _ in 0..<12 {
    for piece in room.gate.hear([Float](repeating: 0, count: 1920), rate: 16000, talking: true) where piece.allSatisfy({ $0 == 0 }) { silent += 1 }
  }
  #expect(silent >= 7)
}

@Test func someoneLouderDoesNotDrownOutThePerson() {
  var room = Room()
  room.play(2, voice: -30)
  room.play(1)
  room.gate.next()
  // A roommate right beside the Mac.
  room.play(3, voice: -12)
  room.play(1)
  room.gate.next(own: false)
  #expect(room.play(2, voice: -30) > 0.8 && room.gate.isReal)
}

@Test func onACallASoftVoiceCountsToo() {
  var room = Room(isFar: true)
  #expect(room.play(4) == 0 && !room.gate.isVoiced)
  #expect(room.play(2, voice: -28) > 0.9)
  // Thinking out loud, 18 dB softer.
  #expect(room.play(3, voice: -46) > 0.9 && room.gate.isReal)
  // It knows at once that the voice stopped, although it still lets the sound through for a moment.
  room.play(0.5)
  #expect(!room.gate.isVoiced)
  room.play(1)
  #expect(room.play(3) == 0)
  for level: Float in [-60, -50, -42] {
    var fan = Room(isFar: true)
    #expect(fan.play(12, room: level) == 0, "a fan at \(level)")
  }
  var keys = Room(isFar: true)
  #expect(keys.play(10, clicks: -34) == 0 && !keys.gate.isReal)
}
