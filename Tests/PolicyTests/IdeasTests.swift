import Foundation
import Testing

@testable import Policy

private let now = Date(timeIntervalSince1970: 1_798_000_000)
private func chats(_ titles: [String]) -> [Ideas.Chat] {
  titles.enumerated().map { .init(title: $1, app: "Claude", updated: now.addingTimeInterval(Double(-$0) * 3600)) }
}
private func journal(_ said: [(String, days: Double)]) -> [Journal.Entry] {
  var journal = Journal()
  for (text, days) in said { journal.add(.request, text, app: "Notes", at: now.addingTimeInterval(-days * 86_400)) }
  return journal.entries
}

@Test func ideasComeFromTheirOwnWork() {
  let ideas = Ideas.make(
    chats: chats(["Garden gate plans", "Timer for Swoop", "Resume", "Swoop colors", "Garden gate hinges", "New look for Swoop"]),
    entries: journal([("how much usage am i at", 3), ("open the notes", 2), ("How much usage am I at?", 1)]), at: now)
  #expect(ideas.map(\.text) == [
    "Open “Garden gate plans” in Claude and tell me where it stands", "What’s left to do in my newest Swoop chat in Claude?", "How much usage am I at?",
  ])
  #expect(Set(ideas.map(\.symbol)).count == 3)
}

@Test func topicsAreNamesOrWholePhrases() {
  #expect(Ideas.topic(["Resume", "Propeller guard designs", "Skills for propeller guard"], besides: "Resume") == "propeller guard")
  // “Mac” and “updates” are in many titles and say nothing, and a first word may only look like a name.
  #expect(Ideas.topic(["Resume", "Mac updates", "Mac battery updates", "Speed of tabs", "Speed on trains"], besides: "Resume") == nil)
  // What the last chat is about is in the first idea already.
  #expect(Ideas.topic(["Colors for Swoop", "Sounds for Swoop"], besides: "Colors for Swoop") == nil)
}

@Test func onlyHarmlessHabitsAreSuggested() {
  func habit(_ text: String) -> String? { Ideas.habit(journal([(text, 2), (text, 1)]), at: now) }
  #expect(habit("open claude desktop") == "Open Claude")
  for text in [
    "auto approve anything in claude", "send Sam the photo", "delete the old photos", "Claude asked: open the notes app", "whats it doing now", "go back to claude", "open notes",
    "type my password in there",
  ] { #expect(habit(text) == nil, "\(text)") }
  // Once isn't often, and neither is what they asked long ago.
  #expect(Ideas.habit(journal([("open the garden list", 1)]), at: now) == nil)
  #expect(Ideas.habit(journal([("open the garden list", 50), ("open the garden list", 40)]), at: now) == nil)
}

@Test func oldOrPrivateChatsAreNotSuggested() {
  let old = Ideas.Chat(title: "Garden", app: "Claude", updated: now.addingTimeInterval(-20 * 86_400))
  let secret = Ideas.Chat(title: "my password is hunter2", app: "Claude", updated: now)
  #expect(Ideas.make(chats: [secret, old], entries: [], at: now).isEmpty)
}

@Test func aPhoneAndMacFromBeforeIdeasStillTalk() throws {
  var state = MacState()
  let before = try JSONEncoder().encode(state)
  #expect(try JSONDecoder().decode(MacState.self, from: before).ideas == nil)
  state.ideas = [Idea(symbol: "folder", text: "Open the garden list")]
  #expect(try JSONDecoder().decode(MacState.self, from: JSONEncoder().encode(state)) == state)
}
