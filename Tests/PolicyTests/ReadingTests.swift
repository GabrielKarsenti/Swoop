import Testing

@testable import Policy

@Test func readingsSettleIntoWords() {
  var reading = Reading()
  #expect(reading.read("Open", at: 0.3) == "Open")
  #expect(reading.read("Open clawed", at: 0.5) == "Open clawed")
  // The newest word changed, so it still counts as the newest.
  #expect(reading.read("Open Claude and", at: 0.7) == "Open Claude")
  #expect(reading.read("Open Claude and write.", at: 0.9) == "Open Claude and write.")
  #expect(!reading.ended(at: 1.2))
  #expect(reading.read("Open Claude and write a", at: 1.1) == "Open Claude and write a")
  #expect(reading.all == "Open Claude and write a")
}

@Test func sentencesEndAfterAPause() {
  var reading = Reading()
  #expect(!reading.ended(at: 5))
  _ = reading.read("Open messages.", at: 1)
  _ = reading.read("Open messages.", at: 1.2)
  #expect(!reading.ended(at: 1.4))
  #expect(reading.ended(at: 1.6))
  _ = reading.read("Open messages and", at: 1.7)
  #expect(!reading.ended(at: 2.6))
  #expect(reading.ended(at: 3.3))
}

@Test func longSpeechKeepsEarlierWords() {
  var reading = Reading()
  _ = reading.read("one two three four", at: 1)
  _ = reading.read("one two three four", at: 1.2)
  reading.keep(2)
  #expect(reading.read("three four five", at: 1.4) == "one two three four five")
  #expect(reading.all == "one two three four five")
  reading.clear()
  #expect(reading.isEmpty)
}
