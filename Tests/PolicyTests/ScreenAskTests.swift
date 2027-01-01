import Foundation
import Policy
import Testing

private func question(_ buttons: [String], _ text: [String] = ["Allow Claude to run this command?", "git push"]) -> Approval.Question {
  Approval.Question(text: text, buttons: buttons)
}

@Test func anAskAndItsAnswerSurviveTheTrip() throws {
  let ask = ScreenAsk(asker: "Claude", title: "Allow Claude to run this command?", details: "git status", note: "Look twice.", yes: "Approve")
  for message in [MacMessage.asks(ask), .asks(nil)] { #expect(try Packet(message).fromMac == message) }
  for message in [PhoneMessage.decide(ask.id, true), .decide(ask.id, false)] { #expect(try Packet(message).fromPhone == message) }
}

@Test func approveMeansTheYesThatCountsOnce() throws {
  for (buttons, yes, no) in [
    (["Deny", "Always allow", "Allow once"], 2, 0), (["Allow once ⏎", "Deny (esc)"], 0, 1), (["Don’t Allow", "OK"], 1, 0), (["Don’t Allow", "Allow"], 1, 0),
    (["Allow Once", "Allow While Using App", "Don’t Allow"], 0, 2), (["Yes", "Yes, and don’t ask again", "No"], 0, 2), (["Allow", "Allow once", "Deny"], 1, 2),
    // The firm no, and not the button that only closes it.
    (["Cancel", "Deny", "Allow"], 2, 1),
  ] {
    let found = try #require(Approval.answers(question(buttons)), "\(buttons)")
    #expect(found == (yes, no, true), "\(buttons)")
    #expect(ScreenAsk(question(buttons), from: "Claude")?.yes == "Approve")
  }
}

@Test func aYesThatLastsSaysSo() throws {
  let lasting = question(["Deny", "Always Allow"])
  #expect(try #require(Approval.answers(lasting)) == (1, 0, false))
  #expect(ScreenAsk(lasting, from: "Claude")?.yes == "Always Allow")
}

@Test func whatIsNotClearStaysOnThePicture() {
  for buttons in [["Allow once"], ["Deny"], ["OK", "Cancel"], ["Yes", "Run", "No"], ["Allow for this chat", "Always allow", "Deny"], []] {
    #expect(ScreenAsk(question(buttons), from: "Claude") == nil, "\(buttons)")
  }
  #expect(ScreenAsk(question(["Deny", "Allow"], [" "]), from: "macOS") == nil)
}

@Test func theWholeQuestionIsToldOrSaidToBeCut() throws {
  let buttons = ["Deny", "Allow once"]
  let plain = try #require(ScreenAsk(question(buttons, ["Terminal", "Allow ChatGPT to run this command?", "cd garden\nswift test"]), from: "ChatGPT"))
  #expect(plain.title == "Allow ChatGPT to run this command?")
  #expect(plain.details == "cd garden\nswift test" && plain.note.isEmpty)
  let pieces = try #require(ScreenAsk(question(buttons, ["Allow Garden to run", "list_plants", "tool?"]), from: "ChatGPT"))
  #expect(pieces.title == "Allow Garden to run list_plants tool?" && pieces.details.isEmpty)
  let long = try #require(ScreenAsk(question(buttons, ["Allow this?", String(repeating: "a", count: 5000) + " rm -rf ~"]), from: "Claude"))
  #expect(long.details.count < 2500 && long.note.contains("longer"))
  #expect(ScreenAsk(question(buttons + ["Show more"]), from: "Claude")?.note.contains("folded") == true)
}

@Test func aKeyInAQuestionStaysOnTheMac() throws {
  let ask = try #require(ScreenAsk(question(["Deny", "Allow once"], ["Allow Claude to run this command?", "curl -H 'Authorization: Bearer tulip1234567' https://example.com"]), from: "Claude"))
  #expect(!(ask.title + ask.details + ask.note).contains("tulip") && ask.note.contains("password"))
}
