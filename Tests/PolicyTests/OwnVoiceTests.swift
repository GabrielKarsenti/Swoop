import Foundation
import Policy
import Testing

/// Made-up voices: a direction for the person, one for the microphone and some chance.
private struct People {
  var seed: UInt64 = 11
  mutating func noise() -> Float {
    seed = seed &* 6364136223846793005 &+ 1442695040888963407
    return Float(Int32(truncatingIfNeeded: seed >> 32)) / Float(Int32.max)
  }
  mutating func direction() -> [Float] {
    let raw = (0..<192).map { _ in noise() }
    let size = raw.reduce(0) { $0 + $1 * $1 }.squareRoot()
    return raw.map { $0 / size }
  }
  /// A sentence that is `like` the voice.
  mutating func say(_ voice: [Float], like: Float = 0.85, seconds: Double = 2) -> OwnVoice.Sample {
    let other = direction()
    let along = zip(other, voice).reduce(0) { $0 + $1.0 * $1.1 }
    let side = zip(other, voice).map { $0 - along * $1 }
    let size = side.reduce(0) { $0 + $1 * $1 }.squareRoot()
    let rest = (1 - like * like).squareRoot()
    return OwnVoice.Sample(zip(voice, side).map { $0 * like + $1 / size * rest }, seconds: seconds)!
  }
}

@Test func aVoiceIsLearnedFromAFewSentences() {
  var people = People()
  let me = people.direction(), someone = people.direction()
  var known = OwnVoice()
  var talk = OwnVoice.Talk()
  // Nobody is left out before the voice is known.
  let early = talk.isOwn(people.say(someone), by: known, at: "mac", ended: true)
  #expect(!known.isReady && early)
  for _ in 0..<5 { known.learn([people.say(me)], at: "mac") }
  #expect(!known.isReady && known.learned == 10)
  known.learn([people.say(me)], at: "mac")
  #expect(known.isReady && known.isFamiliar(with: "mac"))
  talk = OwnVoice.Talk()
  let mine = talk.isOwn(people.say(me), by: known, at: "mac", ended: true)
  let theirs = talk.isOwn(people.say(someone), by: known, at: "mac", ended: true)
  #expect(mine && !theirs)
}

@Test func someoneElseInBetweenIsNotLearned() {
  var people = People()
  let me = people.direction(), tv = people.direction()
  var known = OwnVoice()
  known.learn([people.say(me), people.say(tv), people.say(me), people.say(tv), people.say(me)], at: "mac")
  #expect(known.learned == 6)
  for _ in 0..<4 { known.learn([people.say(me)], at: "mac") }
  #expect(known.isReady && known.likeness(people.say(me), at: "mac")! > 0.7 && known.likeness(people.say(tv), at: "mac")! < 0.35)
  // It started with the TV, and starts over once somebody else keeps talking.
  known = OwnVoice()
  known.learn([people.say(tv)], at: "mac")
  for _ in 0..<12 { known.learn([people.say(me)], at: "mac") }
  #expect(known.isReady && known.likeness(people.say(me), at: "mac")! > 0.7)
}

@Test func aNewMicrophoneIsForgivingUntilItIsKnown() {
  var people = People()
  let me = people.direction(), someone = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  // Through a headset the same voice is only half like it.
  let there = people.say(me, like: 0.55).voice
  var talk = OwnVoice.Talk()
  let first = talk.isOwn(people.say(there, like: 0.85), by: known, at: "headset", ended: true)
  let other = talk.isOwn(people.say(someone), by: known, at: "headset", ended: true)
  #expect(first && !other)
  for _ in 0..<6 { known.learn([people.say(there), people.say(someone)], at: "headset") }
  #expect(known.isFamiliar(with: "headset"))
  #expect(known.likeness(people.say(there), at: "headset")! > 0.7 && known.likeness(people.say(someone), at: "headset")! < 0.35)
  // The first microphone isn't affected.
  #expect(known.likeness(people.say(there), at: "mac")! < 0.6)
}

@Test func onceTheyTalkedOthersNeedToSoundTheSame() {
  var people = People()
  let me = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  let alike = people.say(me, like: 0.38)
  var talk = OwnVoice.Talk()
  let before = talk.isOwn(alike, by: known, at: "headset", ended: true)
  let mine = talk.isOwn(people.say(me, like: 0.9), by: known, at: "headset", ended: true)
  let after = talk.isOwn(alike, by: known, at: "headset", ended: true)
  #expect(before && mine && !after)
}

@Test func shortWordsAreJudgedMoreGently() {
  var people = People()
  let me = people.direction(), tv = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  var talk = OwnVoice.Talk()
  let alone = [
    // “Yes” alone, or with too little to go by, is taken.
    talk.isOwn(people.say(me, like: 0.3, seconds: 0.35), by: known, at: "mac", ended: true),
    talk.isOwn(nil, by: known, at: "mac", ended: true),
  ]
  let during = [
    talk.isOwn(people.say(tv), by: known, at: "mac", ended: true),
    talk.isOwn(nil, by: known, at: "mac", ended: true),
    talk.isOwn(people.say(tv, seconds: 0.35), by: known, at: "mac", ended: true),
  ]
  // The person comes back with one word.
  let back = [
    talk.isOwn(people.say(me, like: 0.6, seconds: 0.35), by: known, at: "mac", ended: true),
    talk.isOwn(nil, by: known, at: "mac", ended: true),
  ]
  #expect(alone == [true, true] && during == [false, false, false] && back == [true, true])
}

@Test func lookingInTheMiddleDecidesNothingYet() {
  var people = People()
  let me = people.direction(), tv = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  var talk = OwnVoice.Talk()
  let middle = talk.isOwn(people.say(tv, seconds: 0.8), by: known, at: "mac", ended: false)
  let end = talk.isOwn(nil, by: known, at: "mac", ended: true)
  #expect(!middle && end)
}

@Test func aCloseCallIsKnownAsOne() {
  var people = People()
  let me = people.direction(), tv = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  var talk = OwnVoice.Talk()
  let mine = talk.isOwn(people.say(me), by: known, at: "mac", ended: true)
  #expect(mine && !talk.isClose)
  let hoarse = talk.isOwn(people.say(me, like: 0.39), by: known, at: "mac", ended: true)
  #expect(!hoarse && talk.isClose)
  let theirs = talk.isOwn(people.say(tv), by: known, at: "mac", ended: true)
  #expect(!theirs && !talk.isClose)
}

@Test func aWrongRefusalCanBePutRight() {
  var people = People()
  let me = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  // A cold.
  let hoarse = people.say(me, like: 0.3).voice
  var talk = OwnVoice.Talk()
  let said = (0..<2).map { _ in people.say(hoarse, seconds: 5) }
  let refused = !talk.isOwn(said[0], by: known, at: "mac", ended: true)
  known.claim(said, at: "mac")
  talk = OwnVoice.Talk()
  let now = talk.isOwn(people.say(hoarse), by: known, at: "mac", ended: true)
  let usual = talk.isOwn(people.say(me), by: known, at: "mac", ended: true)
  #expect(refused && now && usual)
}

@Test func whatWasLearnedIsKeptAndNonsenseIsNot() throws {
  var people = People()
  let me = people.direction()
  var known = OwnVoice()
  for _ in 0..<7 { known.learn([people.say(me)], at: "mac") }
  let again = try JSONDecoder().decode(OwnVoice.self, from: JSONEncoder().encode(known))
  #expect(again == known && again.isReady)
  #expect(OwnVoice.Sample([], seconds: 2) == nil && OwnVoice.Sample([Float](repeating: 0, count: 192), seconds: 2) == nil)
  #expect(OwnVoice.Sample([Float](repeating: .nan, count: 192), seconds: 2) == nil && OwnVoice.Sample(me, seconds: 0) == nil)
  // A model that gives lists of another length has to learn the voice again.
  #expect(known.likeness(OwnVoice.Sample([Float](repeating: 1, count: 64), seconds: 2)!, at: "mac") == nil)
}
