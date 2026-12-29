import Foundation
import Testing

@testable import Policy

@Test func chatsStartOnlyWhenAsked() {
  for said in [
    "start the chat", "chat with support about my order", "Go on their site and chat with an agent for me",
    "keep the chat going until I say stop", "talk to customer service about the refund",
    "have a conversation with the support bot", "take over this chat",
  ] {
    #expect(Chats.asked(said), "\(said)")
  }
  for said in [
    "open a new chat in Claude", "start a new chat", "open ChatGPT", "don't start the chat",
    "how do I chat with support", "send Maya a message", "what is live chat", "read me the chat",
  ] {
    #expect(!Chats.asked(said), "\(said)")
  }
  // Writing to friends takes clearer words.
  #expect(!Chats.asked("start the chat", personal: true))
  #expect(!Chats.asked("chat with Maya", personal: true))
  #expect(Chats.asked("chat with Maya for me until I say stop", personal: true))
  #expect(Chats.personal("com.apple.MobileSMS", nil))
  #expect(Chats.personal("com.google.Chrome", "www.messenger.com"))
  #expect(!Chats.personal("com.google.Chrome", "www.example.com"))
}

@Test func chatMessagesLeaveSecretsAndPromisesToTheUser() {
  #expect(Chats.problem("Hi, I'd like to link two accounts under one login.", known: "") == nil)
  #expect(Chats.problem("My order number is 48213.", known: "my order is 48213") == nil)
  #expect(Chats.problem("My order number is 48213.", known: "check my order") != nil)
  #expect(Chats.problem("My password is hunter", known: "my password is hunter") != nil)
  #expect(Chats.problem("The code is 4821", known: "the code is 4821") != nil)
  // A card number goes only when the user gave it.
  #expect(Chats.problem("My number is 4111 1111 1111 1111", known: "4111 1111 1111 1111") == nil)
  #expect(Chats.problem("My number is 4111 1111 1111 1111", known: "pay with my card") != nil)
  #expect(Chats.problem("Call me at 555-010-1234", known: "my phone is 555 010 1234") == nil)
  #expect(Chats.problem("Yes, I authorize the change.", known: "link the accounts") != nil)
  #expect(Chats.problem("Yes, I'm a real person.", known: "") != nil)
  #expect(Chats.problem("I won't share my password here.", known: "") == nil)
  #expect(Chats.problem("Could you do it for 2 accounts in 2026?", known: "in 2026") == nil)
}

@Test func chatLogReturnsOnlyWhatIsNew() {
  var log = ChatLog()
  let page = ["Example Store", "Hi! How can I help?", "10:31 AM", "Example 187.32", "Send"]
  log.start(with: page)
  log.sent("Hi, my parcel hasn't arrived.")
  #expect(log.unanswered == 1)
  // Our own message, a new time and a price that moves are not an answer.
  let mine = page.map { $0.replacingOccurrences(of: "187.32", with: "187.40") } + ["Hi, my parcel hasn't arrived.", "Delivered", "10:32 AM"]
  #expect(log.read(mine, at: 1).isEmpty)
  #expect(log.read(mine, at: 5).isEmpty)
  #expect(log.read(mine + ["Sam is typing…"], at: 6).isEmpty)
  #expect(log.typing)
  // The answer grows, then settles.
  #expect(log.read(mine + ["Sorry to"], at: 7).isEmpty)
  let answer = mine + ["Sorry to hear that. What is the order number?"]
  #expect(log.read(answer, at: 8).isEmpty)
  #expect(log.read(answer, at: 9).isEmpty)
  #expect(log.read(answer, at: 10) == ["Sorry to hear that. What is the order number?"])
  #expect(log.unanswered == 0)
  #expect(log.read(answer, at: 20).isEmpty)
  // The same short word twice is two messages.
  log.sent("It is on the label.")
  let once = answer + ["It is on the label.", "Okay"]
  _ = log.read(once, at: 21)
  #expect(log.read(once, at: 24) == ["Okay"])
  _ = log.read(once + ["Okay"], at: 25)
  #expect(log.read(once + ["Okay"], at: 28) == ["Okay"])
  // Part of the window going away and coming back is not news.
  _ = log.read(["Send"], at: 30)
  #expect(log.read(once, at: 40).isEmpty)
  #expect(log.read(once, at: 44).isEmpty)
  #expect(log.tail(60) == "You: It is on the label.\nThem: Okay\nThem: Okay")
}

@Test func chatLogNoticesAStuckBot() {
  var log = ChatLog()
  log.start(with: [])
  var page = [String]()
  for n in 0..<4 {
    #expect(!log.stuck)
    page.append("Please choose an option.")
    _ = log.read(page, at: Double(n * 10))
    #expect(log.read(page, at: Double(n * 10 + 3)).count == 1)
  }
  #expect(log.stuck)
}

@Test func chatSteps() {
  #expect(Move.parse("chat 4: Hello there: I need help") == .chat("Hello there: I need help", into: 4))
  #expect(Move.parse("chat here: Thanks") == .chat("Thanks", into: nil))
  #expect(Move.parse("chat: Thanks") == .chat("Thanks", into: nil))
  #expect(Move.parse("chat with them") == nil)
  #expect(Move.parse("await") == .await)
  #expect(Move.parse("ask Which order is it?") == .ask("Which order is it?"))
  #expect(Move.parse("ask") == nil)
  #expect(Move.parse("leave") == .leave)
}

@Test func stopWords() {
  for said in ["stop", "Stop.", "please stop", "okay, stop", "stop the chat", "end the chat", "stop it", "Swoop, stop", "cancel"] {
    #expect(Rules.isStop(said), "\(said)")
  }
  for said in ["stop the music", "don't stop", "please", "tell them to stop", "stop by the store"] {
    #expect(!Rules.isStop(said), "\(said)")
  }
  // That is about more than the request.
  for said in ["stop everything", "Stop everything!", "Swoop, stop everything now", "cancel everything", "stop it all", "please stop all of that"] {
    #expect(Rules.isStop(said) && Rules.stopsAll(said), "\(said)")
  }
  for said in ["stop", "stop it", "cancel", "stop everything from syncing", "don't stop everything", "stop the chat"] { #expect(!Rules.stopsAll(said), "\(said)") }
}

@Test func repeatedNamesStayOutOfTheBox() {
  var log = ChatLog()
  log.start(with: ["Live chat"])
  log.sent("Hello")
  _ = log.read(["Live chat", "Hello", "Robin", "Hi there."], at: 1)
  _ = log.read(["Live chat", "Hello", "Robin", "Hi there."], at: 3)
  _ = log.read(["Live chat", "Hello", "Robin", "Hi there.", "Robin", "How can I help?"], at: 5)
  _ = log.read(["Live chat", "Hello", "Robin", "Hi there.", "Robin", "How can I help?"], at: 7)
  #expect(log.tail(500, tidy: true) == "You: Hello\nThem: Hi there.\nThem: How can I help?")
  #expect(log.tail(500).contains("Them: Robin"))
}
