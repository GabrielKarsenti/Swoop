import Foundation
import Testing

@testable import Policy

@Test func eachKindOfRequestHasItsModel() {
  func order(_ claude: Bool, _ chatGPT: Bool, _ job: Job = .everyday, local: Bool = true) -> [Engine] {
    Engine.order(.init(claude: claude, chatGPT: chatGPT, local: local), for: job)
  }
  #expect(order(true, true) == [.sonnet, .luna, .local])
  #expect(order(true, true, .small) == [.haiku, .luna, .local])
  #expect(order(true, true, .deep) == [.opus, .sol, .sonnet, .luna, .local])
  #expect(order(true, false) == [.sonnet, .local] && order(false, true) == [.luna, .local])
  #expect(order(false, true, .deep) == [.sol, .luna, .local])
  // With both plans off, nothing leaves this Mac, however hard it is.
  for job in [Job.small, .everyday, .deep] {
    #expect(order(false, false, job) == [.local] && order(false, false, job, local: false).isEmpty)
  }
}
@Test func theRouterKnowsWhatARequestTakes() {
  for said in [
    // A mistake costs something, or it is long.
    "buy the blue notebook", "book a table at Sage for two", "order more printer paper", "chat with their support about my refund",
    "negotiate a lower price with the seller", "transfer the domain to my other account", String(repeating: "and then open the next one ", count: 20),
    // Prompts and other writing.
    "tell Claude to fix the login page and make the logo bigger", "prompt it to add a dark mode", "write a prompt for a new chat to finish the export",
    "make this prompt better", "write an email to my professor asking for one more day", "draft a cover letter", "write a story about a pirate who buys a boat",
    "summarize this article", "translate this to Spanish",
    // Knowledge.
    "what's the moment of inertia of a solid disk", "why is the sky blue", "how do heat pumps work", "um so what does torque mean",
    "explain this error", "compare the MacBook Air and the Pro", "what should I buy my mom", "if I flip a coin twice what are the odds of two heads",
    "hey swoop who won the world cup in 1998", "can you explain Laplace transforms",
  ] { #expect(Job(said) == .deep, "\(said)") }
  for said in [
    "open notes", "close the tab", "text Maya that I'll pay her tomorrow", "search for the book Dune", "find my order confirmation", "open the second email",
    "what's on my calendar tomorrow", "do I have any unread messages", "how many files are in my downloads folder", "is anything due tomorrow",
    "what does the last review say", "scroll down", "turn the volume down", "open the prompt box", "reply that I'm on my way", "make this shorter", "next",
  ] { #expect(Job(said) == .everyday, "\(said)") }
}
@Test func theLastWordIsAReminder() {
  #expect(Reminder.line(for: "open notes").isEmpty)
  #expect(Reminder.line(for: "text Maya I'm late").contains("use send"))
  let held = Reminder.line(for: "write an email to Leo but don't send it")
  #expect(held.contains("no send") && !held.contains("use send"))
  #expect(Reminder.line(for: "show me how to export this").contains("teach"))
  #expect(Reminder.line(for: "open notes", failed: "FAILED: Press “OK”. It didn’t react").contains("Don't repeat"))
  #expect(Reminder.line(for: "write to Leo", failed: "FAILED: type here. I couldn’t find a text box in Mail.").contains("first press what opens one"))
  #expect(Move.parse("point 9 Compose") == .press(9, "Compose"))
  #expect(Move.parse("point 90 200 Compose") == .point(90, 200, "Compose"))
  let boxes = [Control(3, "textfield", "To"), Control(4, "textfield", "Subject")]
  #expect(Reminder.line(for: "open notes", boxes: boxes).contains("type 3: … for To, type 4: … for Subject"))
  #expect(Reminder.line(for: "open notes", boxes: [boxes[0]]).isEmpty)
}

private let noon = Date(timeIntervalSince1970: 1_800_000_000)

@Test func aConversationGoesOnUntilALongPause() {
  var talk = Conversation()
  #expect(talk.text(limit: 1000, at: noon).isEmpty && !talk.isActive(noon))
  talk.add("which file has the budget?", did: [], answer: "Budget 2026.xlsx in Documents.", at: noon)
  talk.add("open it", did: ["Opened Budget 2026.xlsx"], answer: "", at: noon + 60)
  let text = talk.text(limit: 1000, at: noon + 120)
  #expect(text == "User: which file has the budget?\nSwoop: Budget 2026.xlsx in Documents.\nUser: open it\nSwoop did: Opened Budget 2026.xlsx")
  #expect(talk.mentions("Budget 2026"))
  // The newest one stays when there is little room.
  #expect(talk.text(limit: 60, at: noon + 120).hasPrefix("User: open it"))
  #expect(talk.text(limit: 1000, at: noon + 60 + 3601).isEmpty)
  talk.add("hello", did: [], answer: "Hi.", at: noon + 9000)
  #expect(talk.all.count == 1)
}
@Test func itKnowsWhenItAsked() {
  var talk = Conversation()
  talk.add("text Maya", did: [], answer: "What should it say?", at: noon)
  #expect(talk.asks(noon + 5) && !talk.asks(noon + 4000))
  talk.add("say hi", did: ["Sent it"], answer: "Sent.", at: noon + 10)
  #expect(!talk.asks(noon + 20))
}
@Test func wordsThatPointBack() {
  for name in ["it", "that", "the second one", "that file", "the last email", "the same thing"] { #expect(Conversation.pointsBack(name), "\(name)") }
  for name in ["Notes", "This American Life", "Item 4", "That Game", "Mail"] { #expect(!Conversation.pointsBack(name), "\(name)") }
  #expect(Conversation.ends("Start over.") && !Conversation.ends("start over the video") && !Conversation.ends("new chat"))
}
@Test func aMessageInTheMiddleIsSorted() throws {
  #expect(Interjection(#"{"kind":"cancel","request":"","answer":""}"#)?.kind == .cancel)
  let next = try #require(Interjection("Sure:\n{\"kind\":\"queue\",\"request\":\" open Spotify \"}\n"))
  #expect(next.kind == .queue && next.request == "open Spotify" && next.answer.isEmpty)
  // Each kind needs its part, and anything else isn't one.
  for bad in [#"{"kind":"question","answer":""}"#, #"{"kind":"change","request":""}"#, #"{"kind":"delete","request":"x"}"#, "cancel", ""] { #expect(Interjection(bad) == nil, "\(bad)") }
  let text = Interjection.prompt(task: "email Dana", done: [], now: "Typing…", conversation: "", screen: "", typed: "how far are you?")
  #expect(text == "TASK: email Dana\nDONE:\n- nothing yet\nNOW: Typing…\nTHE USER TYPED: how far are you?\n")
  for kind in ["question", "cancel", "queue", "change", "add"] { #expect(Interjection.rules.contains("\n" + kind + " ")) }
}
@Test func aPromptAboutTheScreenNeedsALook() {
  for said in ["tell Claude to fix this", "tell claude the chart is wrong", "ask Claude about this error", "prompt it to change that button right here", "tell it what I'm looking at"] {
    #expect(Consent.pointsAtScreen(said), "\(said)")
  }
  for said in ["tell Claude to fix the login page", "prompt it with these: make it faster, add a list", "write a prompt with this: plan my week", "tell it I finished the lab report this morning"] {
    #expect(!Consent.pointsAtScreen(said), "\(said)")
  }
}
