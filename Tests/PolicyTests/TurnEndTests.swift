import Testing

@testable import Policy

/// Goes through words with the seconds they came at, then silence. Gives back when the turn ended.
private func end(_ said: [(Double, String)], until: Double = 40, answers: Bool = false, command: Bool = false, noise: Bool = false) -> Double? {
  var turn = TurnEnd()
  var text = ""
  for step in 0...Int(until * 10) {
    let now = Double(step) / 10
    var voice = noise
    for (at, words) in said where Int(at * 10) == step { (text, voice) = (words, true) }
    if turn.hear(text, voice: voice, at: now, command: command, answers: answers) { return now }
  }
  return nil
}

@Test func thinkingIsNotTheEnd() {
  for text in [
    "Go write a prompt in", "Do two new lines in the codex chat and then", "bring back the old calling version um", "So basically like",
    "Send it to the", "I want you to", "And, uh", "I like how the front page looks. Um",
  ] {
    #expect(TurnEnd.shape(text) == .open, "\(text)")
    // Four seconds of thinking are fine.
    #expect(end([(1, text), (5, text + " do the rest of it.")])! > 6.5, "\(text)")
  }
}

@Test func finishedWordsGoOutSooner() {
  #expect(TurnEnd.shape("Open the propeller chat in Claude.", command: true) == .command)
  #expect(TurnEnd.shape("Is the link for my phone ready?") == .question)
  #expect(TurnEnd.shape("Tell mom I’m not coming to the gym.") == .sentence)
  #expect(TurnEnd.shape("What is this button for?") == .loose)
  #expect(abs(end([(1, "Open Spotify.")], command: true)! - 2) < 0.15)
  #expect(end([(1, "Is the link for my phone ready?")])! < 3)
  #expect(end([(1, "Tell mom I’m not coming to the gym.")])! < 3.2)
}

@Test func answersAndStopDontWait() {
  #expect(end([(1, "Stop.")])! < 1.9)
  #expect(end([(1, "Yes.")], answers: true)! < 1.9)
  // Without a question there is more to come: “No. I want you to text mom.”
  #expect(end([(1, "No."), (3, "No. I want you to text mom.")])! > 4)
}

@Test func slowThinkersGetMoreTime() {
  let quick = end([(1, "Fix the header."), (2, "Fix the header. Then fix the footer.")])!
  let slow = end([(1, "Fix the header and"), (4.5, "Fix the header and then fix the footer.")])!
  #expect(quick - 2 < slow - 4.5 - 1)
}

@Test func noiseCannotHoldATurnForEver() {
  #expect(end([(1, "Tell mom I’m not coming.")], noise: true)! < 8)
  #expect(end([], noise: true) == nil)
}

@Test func nothingWaitsForEver() {
  for text in ["um", "and then", "Send it to the"] { #expect(end([(1, text)])! < 1 + TurnEnd.most + 0.2) }
}

@Test func claudeIsNoClause() {
  #expect(Spoken.names("Prompt clause to delete the top strap") == "Prompt claude to delete the top strap")
  #expect(Spoken.names("Ask clause what it did. Open Messages.") == "Ask claude what it did. Open Messages.")
  for text in ["Open clause 4 of the contract", "Read the clause to me", "Tell clause two apart"] { #expect(Spoken.names(text) == text) }
}

@Test func oldAndNewPhonesUnderstandEachOther() throws {
  #expect(try Packet(PhoneMessage.guess(true)).fromPhone == .guess(true))
  var state = MacState()
  state.request = "um open mail"
  let packet = try Packet(MacMessage.state(state))
  #expect(packet.fromMac == .state(state))
  #expect(!String(decoding: packet.body, as: UTF8.self).contains("clean"))
}

@Test func aThinkingPauseLeavesNoFullStop() {
  let parts = ["Um, so, like, prompt Claude to, um.", "Write a short poem about, like, sailing boats."]
  #expect(TurnEnd.joined(parts) == "Um, so, like, prompt Claude to, um write a short poem about, like, sailing boats.")
  #expect(TurnEnd.request(TurnEnd.joined(parts)) == "So prompt Claude to write a short poem about sailing boats.")
  #expect(TurnEnd.joined(["Send it to.", "Chrome and"], names: ["chrome"]) == "Send it to Chrome and")
  #expect(TurnEnd.joined(["Because.", "I’m late."]) == "Because I’m late.")
  for whole in ["Log in. Then click Save.", "I think so. Open Mail.", "Fix the header. Then fix the footer."] { #expect(TurnEnd.joined([whole]) == whole) }
}

@Test func hesitationIsNoRequest() {
  #expect(TurnEnd.request("Um. Uh.") == nil)
  #expect(TurnEnd.request("Okay.") == "Okay.")
  #expect(TurnEnd.request("Yes.") == "Yes.")
  #expect(TurnEnd.request("Um, what is, like, 12 times 12?") == "What is 12 times 12?")
}
