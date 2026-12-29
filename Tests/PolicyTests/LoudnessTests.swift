import Foundation
import Testing

@testable import Policy

@Test func swoopIsAtAQuarterUntilSomebodyChangesIt() {
  #expect(Loudness.from(nil) == 0.25)
  #expect(Loudness.from("loud") == 0.25)
  #expect(Loudness.from(Double.nan) == 0.25)
}
@Test func aChosenLoudnessIsKept() throws {
  let suite = "local.swoop.assistant.test.loudness"
  let preferences = try #require(UserDefaults(suiteName: suite))
  defer { preferences.removePersistentDomain(forName: suite) }
  for chosen in [0, 0.05, 0.6, 1] {
    preferences.set(chosen, forKey: "loudness")
    #expect(Loudness.from(preferences.object(forKey: "loudness")) == chosen)
  }
  #expect(Loudness.from(-1.0) == 0)
  #expect(Loudness.from(7.0) == 1)
}
@Test func theLoudnessInWords() {
  #expect(Loudness.words(0.25) == "25%")
  #expect(Loudness.words(0.15 + 0.15) == "30%")
  #expect(Loudness.words(0) == "Off")
}
