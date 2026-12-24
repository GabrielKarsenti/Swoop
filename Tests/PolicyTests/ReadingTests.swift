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
  #expect(reading.ended(at: 1.7))
  _ = reading.read("Open messages and", at: 1.8)
  #expect(!reading.ended(at: 2.7))
  #expect(reading.ended(at: 3.4))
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

@Test func aWholeCommandEndsSooner() {
  var reading = Reading()
  _ = reading.read("Open messages", at: 1)
  _ = reading.read("Open messages", at: 1.1)
  #expect(!reading.ended(at: 1.45))
  #expect(reading.ended(at: 1.45, quick: true))
  #expect(!reading.ended(at: 1.3, quick: true))
  // A word that leaves the sentence open always gets its long pause.
  _ = reading.read("Open messages and", at: 2)
  #expect(!reading.ended(at: 3, quick: true))

  let apps: Set<String> = ["messages", "google chrome", "claude", "notes"]
  for text in ["Open Messages.", "open claude", "Open my notes", "scroll down", "open chrome", "go to YouTube"] {
    #expect(Finished.command(text, names: apps), "\(text)")
  }
  for text in [
    "open", "messages", "open google", "open the", "open messages and", "open messages and text", "what time is it",
    "write a prompt", "type hello there", "open the thing from yesterday",
  ] {
    #expect(!Finished.command(text, names: apps), "\(text)")
  }
}
