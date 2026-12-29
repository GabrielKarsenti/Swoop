import Testing

@testable import Policy

@Suite struct HearingTests {
  @Test func theCarefulModelUsuallyWins() {
    #expect(Hearing.choose(quick: "close zone and also", careful: "No Flow Zone, and also") == "No Flow Zone, and also")
    #expect(Hearing.choose(quick: "hello there", careful: nil) == "hello there")
    #expect(Hearing.choose(quick: "hello there", careful: " ") == "hello there")
  }
  @Test func nothingIsMadeUpOutOfNoise() {
    #expect(Hearing.choose(quick: "", careful: "Yes.") == "")
    #expect(Hearing.choose(quick: "", careful: "I will be there at nine") == "I will be there at nine")
  }
  @Test func lostOrGoingInCircles() {
    let long = "one two three four five six seven eight nine ten eleven twelve"
    #expect(Hearing.choose(quick: long, careful: "One two.") == long)
    #expect(Hearing.choose(quick: "send it to them", careful: Array(repeating: "send it", count: 9).joined(separator: " ")) == "send it to them")
    #expect(Hearing.choose(quick: "no no no no no no no", careful: "No, no, no, no, no, no, no.") == "No, no, no, no, no, no, no.")
  }
  @Test func namesOfTheDictionaryComeBack() {
    let names = ["Noctal", "Wispr Flow", "Claude", "Canvas"]
    #expect(Hearing.choose(quick: "open Noctal now", careful: "Open noctil now.", names: names) { $0 != "noctil" } == "Open Noctal now.")
    #expect(Hearing.choose(quick: "ask Claude, please", careful: "Ask cloud, please.", names: names) { _ in true } == "Ask Claude, please.")
    // It sounds nothing like it.
    #expect(Hearing.choose(quick: "open Noctal now", careful: "Open the door now.", names: names) == "Open the door now.")
  }
}

@Suite struct TailTests {
  @Test func onlyTheNewWordsAreHandedOver() {
    #expect(Hearing.tail(of: "Open the calendar, and add lunch.", after: "Open the calendar.", like: "and at lunch") == "and add lunch.")
    #expect(Hearing.tail(of: "Add lunch.", after: "", like: "at lunch") == "Add lunch.")
  }
  @Test func earlierWordsMayReadDifferentlyNow() {
    #expect(Hearing.tail(of: "Where I plan, if I go from all to do now, it breaks.", after: "Where I do plan. Or if I go", like: "from all to do now it breaks") == "from all to do now, it breaks.")
    #expect(Hearing.tail(of: "Send it.", after: "Send it.", like: "okay") == "")
  }
  @Test func aRepeatedWordBelongsToTheNewSentence() {
    #expect(Hearing.tail(of: "Yes. Yes.", after: "Yes.", like: "yes") == "Yes.")
  }
}
