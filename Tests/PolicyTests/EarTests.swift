import CoreGraphics
import Foundation
import Testing

@testable import Policy

/// Feed speech the way the recognizer does: the transcript grows a word at a time.
private func say(_ ear: inout Ear, _ text: String, from start: Double = 0) -> [Heard] {
  let words = text.split(separator: " ").map(String.init)
  var events = [Heard]()
  for n in words.indices {
    let partial = words[...n].joined(separator: " ")
    // The newest word grows a few letters at a time.
    if words[n].count > 3 {
      events += ear.hear(
        String(partial.dropLast(words[n].count - 2)), at: start + Double(n) * 0.32 - 0.1, ended: false)
    }
    events += ear.hear(partial, at: start + Double(n) * 0.32, ended: false)
    events += ear.hear(partial, at: start + Double(n) * 0.32 + 0.16, ended: false)
  }
  return events + ear.hear(text, at: start + Double(words.count) * 0.32, ended: true)
}
private func typed(_ events: [Heard]) -> String {
  events.reduce("") { if case .text(let more) = $1 { return $0 + more } else { return $0 } }
}
private let chrome = Intent.action(.open("com.google.Chrome"))
private func ear() -> Ear {
  Ear { ["chrome", "claude", "messages", "gmail"].contains(Rules.normal($0)) }
}

@Test func opensTheAppThenTypesWhileSpeaking() {
  var ear = ear()
  let events = say(&ear, "open claude and write a prompt that says make the button blue and then open the menu")
  // The app opens before the text begins, and exactly once.
  #expect(events.first == .early([.app("claude")]))
  let write = events.firstIndex(of: .write([], field: "prompt"))
  #expect(write == 1)
  #expect(typed(events) == "Make the button blue and then open the menu")
  // Words arrive one by one, not at the end.
  #expect(events.filter { if case .text = $0 { return true } else { return false } }.count > 6)
  #expect(events.last == .pause)
  #expect(ear.typing)
}

@Test func aRequestSaidInOneGo() {
  var ear = ear()
  let events = say(
    &ear, "open claude and write into the prompt write a prompt that says that the page should be faster")
  #expect(events.contains(.early([.app("claude")])))
  #expect(events.contains(.write([], field: "prompt")))
  #expect(typed(events) == "The page should be faster")
}

@Test func typingContinuesAcrossPausesUntilTold() {
  var ear = ear()
  _ = say(&ear, "type hello there")
  #expect(typed(say(&ear, "this is the second part")) == " this is the second part")
  // A sentence that merely starts like a command is still text.
  #expect(
    typed(say(&ear, "open the settings page and fix the bug"))
      == " open the settings page and fix the bug")
  #expect(say(&ear, "stop typing") == [.doneTyping])
  #expect(!ear.typing)
}

@Test func waysToStopTyping() {
  for (phrase, text) in [
    ("that's it", ""), ("i'm done", ""), ("stop", ""), ("and one more thing stop typing", " and one more thing"),
  ] {
    var ear = ear()
    _ = say(&ear, "type hello there")
    let events = say(&ear, phrase)
    #expect(typed(events) == text, "\(phrase)")
    #expect(events.last == .doneTyping, "\(phrase)")
  }
  // The same words inside a sentence are just text.
  var ear = ear()
  let events = say(&ear, "type please stop doing that every time")
  #expect(typed(events) == "Please stop doing that every time")
  var literal = ear
  literal.endTyping()
  #expect(typed(say(&literal, "type open chrome")) == "Open Chrome")
  #expect(ear.typing)
}

@Test func aStuckSentenceGoesOnAsOne() {
  var ear = ear()
  _ = ear.hear("start a new session and write a prompt that says clean", at: 1, ended: false)
  ear.handOver()
  #expect(ear.hear("start a new session and write a prompt that says clean the", at: 2, ended: false) == [])
  let all = "start a new session and write a prompt that says clean the sidebar"
  #expect(ear.hear(all, at: 3, ended: true) == [.command(all, done: [])])
  #expect(say(&ear, "open chrome") != [])
  ear.handOver()
  #expect(ear.hear("stop", at: 1, ended: true) == [.stop])
}

@Test func commandsWhileTyping() {
  var ear = ear()
  _ = say(&ear, "type hello there")
  #expect(say(&ear, "scratch that") == [.scratch])
  #expect(say(&ear, "clean that up") == [.tidy])
  #expect(ear.typing)
  // Sending ends the text, then waits for the countdown.
  var sender = ear
  #expect(say(&sender, "send it") == [.doneTyping, .yes(.send)])
  #expect(say(&ear, "open chrome") == [.doneTyping, .command("open chrome", done: [])])
  _ = say(&ear, "type hello again")
  #expect(typed(say(&ear, "the page should be faster")) == " the page should be faster")
  #expect(say(&ear, "swoop scroll down") == [.doneTyping, .command("scroll down", done: [])])
  _ = say(&ear, "type hello again")
  #expect(
    say(&ear, "Swoop, that's not how I sign off emails") == [.doneTyping, .command("that's not how I sign off emails", done: [])])
}

@Test func aPauseInsideTheRequest() {
  var ear = ear()
  let first = say(&ear, "open claude and write a prompt")
  #expect(first.last == .write([], field: "prompt"))
  #expect(typed(say(&ear, "that says fix the login page")) == "Fix the login page")
}

@Test func waysToAskForTyping() {
  for (phrase, field, text) in [
    ("type hello world", nil, "Hello world"),
    ("write a message that says see you soon", "message", "See you soon"),
    ("write a message saying see you soon", "message", "See you soon"),
    ("type in the search bar red shoes", "search", "Red shoes"),
    ("write in the chat box good morning", "chat", "Good morning"),
    ("please type out the plan is ready", nil, "The plan is ready"),
    ("write down buy some milk", nil, "Buy some milk"),
    ("write a prompt asking claude to fix my code", "prompt", "Fix my code"),
    ("type a letter to santa", nil, "A letter to santa"),
    ("start typing", nil, ""),
  ] as [(String, String?, String)] {
    var ear = ear()
    let events = say(&ear, phrase)
    #expect(events.first == .write([], field: field), "\(phrase) \(events)")
    #expect(typed(events) == text, "\(phrase)")
  }
  // Swoop writes these itself, so nothing is typed word for word.
  for phrase in ["write a poem about dogs", "write a prompt about dogs", "what should i write"] {
    var ear = ear()
    #expect(say(&ear, phrase) == [.command(phrase, done: [])], "\(phrase)")
  }
}

@Test func inAnAppFirst() {
  var ear = ear()
  let events = say(&ear, "in claude write a prompt that says hello")
  #expect(events.contains(.write([.app("claude")], field: "prompt")))
  #expect(typed(events) == "Hello")
}

@Test func theMicKeepsListening() {
  var ear = ear()
  #expect(say(&ear, "open chrome").last == .command("open chrome", done: []))
  #expect(say(&ear, "scroll down").last == .command("scroll down", done: []))
  #expect(say(&ear, "stop") == [.stop])
  #expect(say(&ear, "what is the capital of france").last == .command("what is the capital of france", done: []))
  // Talk in the room is not a request.
  #expect(say(&ear, "yeah i was thinking the same thing") == [.ignored("yeah i was thinking the same thing")])
  #expect(say(&ear, "") == [])
  #expect(say(&ear, "turn off the mic") == [.sleep])
}

@Test func stopWaitsForWhatComesAfterIt() {
  // Said alone, it counts a moment later, without a pause.
  var ear = ear()
  ear.isWorking = true
  #expect(ear.hear("stop", at: 1, ended: false) == [] && ear.hear("stop", at: 1.2, ended: false) == [])
  #expect(ear.hear("stop", at: 1.32, ended: false) == [.stop] && ear.hear("stop", at: 1.6, ended: false) == [] && ear.hear("stop", at: 1.9, ended: true) == [])
  // As the beginning of a sentence it ends nothing.
  for text in ["stop watching the gate", "cancel my timer", "stop approving what chatgpt asks", "stop the music"] {
    var other = ear
    other.attend()
    #expect(say(&other, text) == [.command(text, done: [])], "\(text)")
  }
  #expect(say(&ear, "stop everything") == [.halt] && say(&ear, "please stop") == [.stop])
  // Said slowly, the first word already ended the request, and the rest still counts.
  #expect(ear.hear("stop", at: 1, ended: false) + ear.hear("stop", at: 1.4, ended: false) + ear.hear("stop everything", at: 1.8, ended: false) + ear.hear("stop everything", at: 2.2, ended: true) == [.stop, .halt])
}
@Test func wordsForTheRunningRequest() {
  // “Type my name there too” goes to the request and doesn't open a box.
  var ear = ear()
  ear.isBusy = true
  ear.attend()
  #expect(say(&ear, "type my name there too") == [.command("type my name there too", done: [])] && !ear.typing)
  #expect(say(&ear, "and write a message that says see you soon") == [.command("and write a message that says see you soon", done: [])] && !ear.typing)
  ear.isBusy = false
  ear.attend()
  #expect(say(&ear, "type my name there too").first == .write([], field: nil))
}
@Test func shortAnswersOnlyWhenTheyAreExpected() {
  var ear = ear()
  for text in ["no", "yeah", "okay"] { #expect(say(&ear, text).allSatisfy { if case .ignored = $0 { true } else if case .yes = $0 { true } else { false } }, "\(text)") }
  ear.expected = ["no", "yeah", "okay", "hold on", "go on"]
  for text in ["no", "yeah", "okay", "hold on", "go on"] { #expect(say(&ear, text) == [.command(text, done: [])], "\(text)") }
}

@Test func earlyStepsRunOnceAndMustStillMatch() throws {
  var ear = ear()
  let events = say(&ear, "open chrome and go to gmail")
  #expect(events.first == .early([chrome]))
  guard case .command(let text, let done) = events.last else {
    Issue.record("Expected a command")
    return
  }
  #expect(done == [chrome])
  let rest = try Ahead.remaining(in: Router.route(text, spoken: true), after: done)
  #expect(rest.count == 1)
  #expect(throws: RoutingError.self) { try Ahead.remaining(in: [.app("paper")], after: done) }
  // Only harmless steps run early, and a change of mind stops them.
  for phrase in [
    "press send and open chrome", "type hello and open chrome", "open chrome no wait open safari and scroll down",
  ] {
    var other = ear
    #expect(!say(&other, phrase).contains { if case .early = $0 { return true } else { return false } }, "\(phrase)")
  }
}

@Test func wordsAreHandedOverOnce() {
  var stream = WordStream()
  #expect(stream.update(["make"], ended: false) == [])
  #expect(stream.update(["make", "the", "but"], ended: false) == ["make", "the"])
  #expect(stream.update(["make", "the", "button"], ended: false) == [])
  // An earlier word changes after it was typed. Nothing is repeated.
  #expect(stream.update(["take", "the", "button", "blue"], ended: false) == ["button"])
  #expect(stream.update(["take", "the", "button", "blue"], ended: true) == ["blue"])
}

@Test func punctuationAndNames() {
  func text(_ words: String) -> String {
    var scribe = Scribe()
    return scribe.write(words.split(separator: " ").map(String.init), ended: true)
  }
  #expect(text("hello comma how are you question mark i'm fine period thanks") == "Hello, how are you? I’m fine. Thanks")
  #expect(text("i asked claude and chatgpt") == "I asked Claude and ChatGPT")
  #expect(text("over a long period of time") == "Over a long period of time")
  #expect(text("one question about that") == "One question about that")
  #expect(text("he said open quote go close quote") == "He said “go”")
  #expect(text("comma") == "Comma")
}

@Test func typedRequestsKeepTheirPunctuation() throws {
  #expect(
    try Router.route("Open Claude and write a prompt that says: Fix it, please.") == [
      .app("Claude"), .write("Fix it, please.", field: "prompt"),
    ])
  #expect(
    try Router.route("open claude and write a prompt about dogs") == [
      .app("claude"), .draft("write a prompt about dogs", field: "prompt"),
    ])
  #expect(try Router.route("write a prompt about dogs") == [.question("write a prompt about dogs")])
}

@Test func bookmarksAndApps() throws {
  for text in ["open my canvas bookmark", "open canvas from my bookmarks bar", "open bookmark canvas"] {
    #expect(try Router.route(text) == [.bookmark("canvas")], "\(text)")
  }
  #expect(try Router.route("go to messages") == [.app("messages")])
  #expect(try Router.route("go to the next page") == [.press("go to the next page")])
  #expect(try Router.route("okay so can you open messages") == [.app("messages")])
}

@Test func knowsWhereToLook() {
  let usage = Places.find("How much usage do I have left in Claude?")
  #expect(usage?.url.absoluteString == "https://claude.ai/settings/usage")
  #expect(Places.find("how much codex usage do I have left")?.url.host == "chatgpt.com")
  #expect(Places.find("what's on my calendar tomorrow")?.url.host == "calendar.google.com")
  #expect(Places.find("do I have any new emails")?.url.host == "mail.google.com")
  for text in ["how do I use Claude", "what is Claude", "who won the world cup"] {
    #expect(Places.find(text) == nil, "\(text)")
  }
  #expect(Places.find("when is my next class")?.url.host == "calendar.google.com")
  #expect(Places.find("what did my manager email me")?.url.host == "mail.google.com")
  #expect(Places.find("when does my package arrive")?.url.host == "mail.google.com")
  // Searching the web can't answer a question about the user's own account.
  let bank = "how much money is in my checking account"
  #expect(Places.suggested("LOOK: https://www.bankofamerica.com/", for: bank) == nil)
  let question = "what's the weather"
  #expect(Places.suggested("LOOK: claude.ai/settings/usage", for: question)?.url.host == "claude.ai")
  #expect(
    Places.suggested("LOOK: search weather in Boston", for: question)?.url.absoluteString
      == "https://www.google.com/search?q=weather%20in%20Boston")
  // An invented or unsafe address becomes a search for the question itself.
  for reply in ["LOOK: my-weather-login.example", "LOOK: javascript:alert(1)", "LOOK", "LOOK: claude.ai.evil.com/a"] {
    #expect(Places.suggested(reply, for: question)?.url.host == "www.google.com", "\(reply)")
  }
  #expect(Places.suggested("Paris", for: question) == nil)
  #expect(Places.settled("Shakespeare wrote it.\n\nLOOK: search Hamlet") == "Shakespeare wrote it.")
  #expect(Places.settled("I cannot access your accounts.\n\nLOOK: claude.ai/settings/usage") == nil)
  #expect(
    Places.suggested("I cannot access that.\n\nLOOK: claude.ai/settings/usage", for: "x")?.url.path
      == "/settings/usage")
  #expect(Places.givesUp("I don’t have access to your specific account details."))
  #expect(!Places.givesUp("The capital of France is Paris."))
}

@Test func macFacts() {
  #expect(Fact.parse("How much battery do I have left?") == .battery)
  #expect(Fact.parse("how much storage is left") == .storage)
  #expect(Fact.parse("what time is it") == .time)
  #expect(Fact.parse("what time is it in Tokyo") == nil)
  #expect(Fact.parse("how much battery does my phone have") == nil)
}

@Test func routesAndMissesLiveInTheNote() throws {
  let now = Date(timeIntervalSince1970: 1_798_000_000)
  let page = try #require(URL(string: "https://claude.ai/settings/usage"))
  var note = Lessons.add(miss: "open my recipe page", reason: "Couldn’t find it", to: Lessons.template, at: now)
  note = Lessons.add(miss: "how much usage do I have left in Claude", reason: "No answer", to: note, at: now)
  #expect(Lessons(markdown: note).misses.count == 2)
  note = Lessons.add(route: .init(question: "how much usage do I have left in Claude", url: page), to: note, at: now)
  let lessons = Lessons(markdown: note)
  #expect(lessons.misses == ["open my recipe page"])
  #expect(lessons.route(for: "how much Claude usage is left") == page)
  #expect(lessons.route(for: "how much milk is left") == nil)
  #expect(Lessons(markdown: Lessons.solve("Open my recipe page", in: note)).misses.isEmpty)
  // Searches and long identifiers are never kept.
  #expect(Lessons.page(URL(string: "https://www.google.com/search?q=private")!) == nil)
  #expect(Lessons.page(URL(string: "https://claude.ai/settings/usage?session=abc")!) == page)
  #expect(Feedback.parse("learn that") == .keep)
}

@Test func theRightBox() {
  let window = CGRect(x: 0, y: 0, width: 1400, height: 900)
  func score(_ role: String, _ label: String, _ y: CGFloat, _ field: String?, _ bundle: String, focused: Bool = false) -> Int {
    Layouts.score(
      .init(role: role, label: label, frame: CGRect(x: 300, y: y, width: 800, height: 40), focused: focused),
      field: field, window: window, bundle: bundle)
  }
  let claude = "com.anthropic.claudefordesktop"
  #expect(score("AXTextArea", "Write your prompt to Claude", 800, "prompt", claude) > score("AXTextField", "Search", 60, "prompt", claude, focused: true))
  let chrome = "com.google.Chrome"
  #expect(score("AXTextField", "Address and search bar", 60, "address", chrome) > score("AXTextArea", "Message Body", 700, "address", chrome))
  #expect(score("AXTextArea", "Message Body", 700, "message", chrome) > score("AXTextField", "Address and search bar", 60, "message", chrome, focused: true))
  #expect(Layouts.labels(for: "open the sidebar", in: claude).contains("toggle sidebar"))
  #expect(Layouts.labels(for: "start a new chat", in: claude).first == "new chat")
  #expect(Layouts.labels(for: "start a new session", in: claude).first == "new session")
  #expect(Layouts.bare("Start a new session") == "new session" && Layouts.bare("press the Buy now button") == "buy now")
}

@Test func rememberedPlacesFollowTheWindow() throws {
  var memory = LayoutMemory()
  let old = CGRect(x: 0, y: 30, width: 1000, height: 800)
  memory.learn("New chat", in: "a.b", role: "AXButton", label: "New chat", at: CGRect(x: 20, y: 80, width: 40, height: 20), window: old)
  let spot = try #require(memory.spot("new chat", in: "a.b"))
  #expect(LayoutMemory.places(spot, in: old) == [CGPoint(x: 40, y: 90)])
  let moved = CGRect(x: 200, y: 130, width: 1400, height: 1000)
  let places = LayoutMemory.places(spot, in: moved)
  #expect(places.first == CGPoint(x: 240, y: 190))
  #expect(places.allSatisfy(moved.contains))
  #expect(memory.spot("new chat", in: "c.d") == nil)
  memory.learn("my password", in: "a.b", role: "AXButton", label: "Password", at: old, window: old)
  #expect(memory.spots.count == 1)
  memory.forget("new chat", in: "a.b")
  #expect(memory.spots.isEmpty)
}

@Test func namedButtonsNeedTheirName() {
  let chrome = "com.google.Chrome"
  func decide(_ label: String, explicit: Bool = true, bundle: String = "com.google.Chrome") -> ActionPolicy.Decision {
    ActionPolicy.decide(.press(1), bundle: bundle, controls: [Control(1, "AXButton", label)], explicit: explicit, quick: true)
  }
  for label in ["Save", "Download", "Continue", "Reply", "Done", "Close"] {
    #expect(decide(label) == .review)
    // A model can never choose these by itself.
    #expect(decide(label, explicit: false) == .blocked)
    #expect(decide(label, bundle: "com.apple.Notes") == .review)
  }
  for label in ["Send", "Delete", "Post", "Submit"] {
    // Auto-approve doesn't cover these: they always wait for a spoken yes or a click.
    #expect(decide(label).disposition(autoApprove: true) == .review)
    #expect(decide(label, explicit: false) == .blocked)
  }
  for label in ["Buy now", "Pay", "Allow", "Sign in", "Install"] {
    #expect(decide(label) == .confirm && decide(label, explicit: false) == .blocked)
  }
  #expect(decide("Enter password") == .blocked)
  #expect(ActionPolicy.decide(.bookmark("Canvas"), bundle: chrome, explicit: true, quick: true) == .review)
  #expect(ActionPolicy.decide(.bookmark("Canvas"), bundle: chrome, explicit: false, quick: true) == .blocked)
  #expect(ActionPolicy.decide(.dictate, bundle: "com.apple.Passwords", explicit: true, quick: true) == .blocked)
  #expect(ActionPolicy.decide(.dictate, bundle: "com.apple.Terminal", explicit: true, quick: true) == .review)
}

@Test func escapeTwiceWhileListening() {
  var filter = ShortcutFilter()
  func escape(_ time: Double, relaxed: Bool) -> ShortcutFilter.Action {
    let action = filter.receive(
      code: 53, down: true, flags: [], repeated: false, visible: true, relaxed: relaxed, at: time)
    _ = filter.receive(code: 53, down: false, flags: [], repeated: false, visible: true)
    return action
  }
  #expect(escape(10, relaxed: true) == .pass)
  #expect(escape(12, relaxed: true) == .pass)
  #expect(escape(12.6, relaxed: true) == .leave)
  #expect(escape(14, relaxed: true) == .pass)
  #expect(escape(16, relaxed: false) == .leave)
}

@Test func thingsInsideAnApp() {
  #expect(Router.split("a new chat in Claude")?.app == "claude")
  #expect(Router.split("a new chat in Claude")?.thing == "a new chat")
  #expect(Router.split("claude") == nil)
  #expect(Router.repeats("A little more."))
  #expect(!Router.repeats("open more"))
}

/// What the recognizer really returned for these sentences, spoken by Swoop's own voice.
@Test func mishearingsStillWork() throws {
  for (heard, app, text) in [
    ("open clot and write prompt that says make the button blue", "claude", "Make the button blue"),
    ("open clod and wright prompt that says make the button blue", "claude", "Make the button blue"),
    ("in clyde wrighty prompt that says hello", "claude", "Hello"),
    ("open messages and writing message that says i am on my way", "messages", "I am on my way"),
    ("open chat and type summarize my notes", "chatgpt", "Summarize my notes"),
  ] {
    var ear = ear()
    let events = say(&ear, heard)
    #expect(typed(events) == text, "\(heard)")
    let opened = events.contains {
      switch $0 {
      case .early(let steps), .write(let steps, _): steps == [.app(app)]
      default: false
      }
    }
    #expect(opened, "\(heard) \(events)")
  }
  for (heard, meant) in [
    ("open clyde", "open claude"), ("open chrome and go to jamail", "open chrome and go to gmail"),
    ("starting new chat and claude", "start a new chat in claude"),
    ("open these sidebar", "open the sidebar"), ("close this town", "close this tab"),
    ("open finder and movie it laft", "open finder and move it left"),
    ("how much badtery did i have left", "how much battery did i have left"),
    ("open cloud code", "open claude code"),
    ("how much usage do i have left in clot", "how much usage do i have left in claude"),
  ] {
    #expect(Spoken.fix(heard) == meant)
  }
  for text in ["what is a blood clot", "is it safe in the cloud", "open the chat window", "move it right"] {
    #expect(Spoken.fix(text) == text)
  }
  var ear = ear()
  _ = say(&ear, "open chrome")
  #expect(say(&ear, "turn on the mic") == [.sleep])
  #expect(Fact.parse(Spoken.fix("how much badtery did i have left")) == .battery)
}

@Test func aQuestionMayFollowACommand() throws {
  for spoken in [true, false] {
    let steps = try Router.route("open finder and what time is it", spoken: spoken)
    #expect(steps.count == 2 && steps[0] == .action(.open("com.apple.finder")), "\(steps)")
    #expect(steps.last == (try Router.route("what time is it", spoken: spoken).first))
  }
  // Naming things with “and” still means one thing, and nonsense still stops.
  #expect(try Router.route("what is salt and how is it made").count == 1)
  #expect(try Router.route("search for salt and how it is made").count == 1)
  #expect(throws: RoutingError.self) { try Router.route("open finder then blorp the thing") }
}

@Test func lookupsOnlyFollowLinksAndTabs() throws {
  let page = URL(string: "https://chatgpt.com/settings/usage")!
  func ok(_ role: String, _ subrole: String = "", _ link: String? = nil, from: URL? = nil) -> Bool {
    Places.step(role: role, subrole: subrole, link: link.flatMap(URL.init), from: from ?? page)
  }
  #expect(ok("AXLink", "", "https://chatgpt.com/settings/billing"))
  #expect(ok("AXRadioButton", "AXTabButton"))
  for role in ["AXButton", "AXCheckBox", "AXRadioButton", "AXMenuItem", "AXPopUpButton"] {
    #expect(!ok(role), "\(role)")
  }
  // Other sites only from search results, and never without a visible address.
  #expect(!ok("AXLink", "", "https://example.com/win"))
  #expect(!ok("AXLink"))
  let search = URL(string: "https://www.google.com/search?q=x")
  #expect(ok("AXLink", "", "https://example.com/hours", from: search))
  #expect(Places.personal("how much usage do I have left in Claude"))
  #expect(!Places.personal("who won the Knicks game"))
}

@Test func teachingWhereAnAnswerLives() {
  for question in ["how much money is in my checking account", "how much usage do I have left in Claude"] {
    let route = Lessons.route(question, "go to example.org/usage")
    #expect(route?.url.absoluteString == "https://example.org/usage", "\(question)")
    guard let route else { continue }
    let note = Lessons.add(route: route, to: Lessons.template, at: Date())
    #expect(Lessons(markdown: note).route(for: question)?.host == "example.org")
  }
  #expect(Lessons.route("inbox", "go to example.org") == nil)
}

@Test func theWholeSentenceCorrectsWhatWasTyped() {
  var ear = Ear()
  ear.startTyping()
  // Two words could still become a command, so they wait for the third.
  #expect(ear.hear("Add a", at: 1, ended: false) == [])
  #expect(ear.hear("Add a blue", at: 1.2, ended: false) == [.text("Add a")])
  #expect(ear.hear("Add a blue door.", at: 2, ended: true) == [.text(" blue door."), .pause])
  #expect(ear.hear("I'm that", at: 3, ended: false) == [])
  #expect(ear.hear("Scratch that.", at: 4, ended: true) == [.scratch])
  // A command that first sounded like three words takes them back.
  #expect(ear.hear("Is crash that", at: 4.5, ended: false) == [.text(" Is crash")])
  #expect(ear.hear("Scratch that.", at: 5, ended: true) == [.fix(9, ""), .scratch])
  #expect(ear.typing)
  // A wrong word in the middle is replaced, and the words before it stay.
  #expect(ear.hear("Paint the wool", at: 5, ended: false) == [.text(" Paint the")])
  #expect(ear.hear("Paint the wool red", at: 6, ended: false) == [.text(" wool")])
  #expect(ear.hear("Paint the wall red.", at: 7, ended: true) == [.fix(3, "all red."), .pause])
  // Nothing changed, so nothing is taken back.
  #expect(ear.hear("Then stop and", at: 8, ended: false) == [.text(" Then stop")])
  #expect(ear.hear("Then stop and rest.", at: 9, ended: true) == [.text(" and rest."), .pause])
  #expect(ear.hear("Stop typing.", at: 10, ended: true) == [.doneTyping])
}

@Test func chattyRequestsGoToTheBrainWhole() throws {
  var ear = Ear()
  let words = "Hey, can you pull up Claude, start a new session, and write a prompt telling it to clean the sidebar?"
  // Nothing is typed on a guess while the first half is unclear.
  #expect(ear.hear("Hey, can you pull up Claude, start a new session, and write a prompt telling it to clean", at: 3, ended: false).allSatisfy {
    if case .early = $0 { return true } else { return false }
  })
  let events = ear.hear(words, at: 5, ended: true)
  guard case .command(words, _)? = events.last else {
    Issue.record("\(events)")
    return
  }
  // A clear first half still works right away.
  var quick = Ear()
  _ = quick.hear("Hey can you open Claude and write a prompt that says", at: 1, ended: false)
  let typed = quick.hear("Hey can you open Claude and write a prompt that says fix the door now", at: 2, ended: false)
  #expect(typed.contains(.write([.app("Claude")], field: "prompt")) || quick.typing)
  #expect(try Router.route("pull up Claude", spoken: true) == Router.route("open Claude", spoken: true))
}

@Test func sendItInTheSameBreath() {
  var ear = Ear()
  ear.startTyping()
  _ = ear.hear("Add a footer, send", at: 1, ended: false)
  let events = ear.hear("Add a footer, send it.", at: 2, ended: true)
  #expect(Array(events.suffix(2)) == [.doneTyping, .yes(.send)])
  #expect(!ear.typing)
  // “… and send it” at the very end is a yes too. In the middle it stays text.
  var other = Ear()
  other.startTyping()
  #expect(other.hear("Finish the letter and send it.", at: 1, ended: true) == [.text("Finish the letter"), .doneTyping, .yes(.send)])
  other.startTyping()
  #expect(other.hear("Finish the letter and send it to Leo.", at: 1, ended: true) == [.text("Finish the letter and send it to Leo."), .pause])
  other.endTyping()
  other.startTyping()
  #expect(other.hear("Finish the letter, but don't send it yet.", at: 1, ended: true) == [.text("Finish the letter"), .pause])
  other.endTyping()
  other.startTyping()
  #expect(other.hear("It's ready, don't send it.", at: 2, ended: true).last == .pause)
}

@Test func scratchThatWorksInTheMiddleOfABreath() {
  func typed(_ parts: [String], before: String = "") -> (String, [Heard]) {
    var ear = Ear()
    ear.startTyping()
    var text = ""
    var past = [String]()
    var all = [Heard]()
    for (i, part) in parts.enumerated() {
      let words = part.split(separator: " ").map(String.init)
      for n in 1...words.count {
        let ended = n == words.count
        for event in ear.hear(words.prefix(n).joined(separator: " "), at: Double(i) * 20 + Double(n) * 0.2, ended: ended) {
          all.append(event)
          switch event {
          case .text(let more): text += more
          case .fix(let count, let more): text = text.dropLast(count) + more
          case .pause: past.append(text)
          case .scratch:
            _ = past.popLast()
            text = past.last ?? ""
          default: break
          }
        }
      }
    }
    return (text.trimmingCharacters(in: .whitespaces), all)
  }
  #expect(typed(["The quick fox jumps. Scratch that. The slow fox sleeps."]).0 == "The slow fox sleeps.")
  #expect(typed(["The quick fox jumps, scratch that, the slow fox sleeps."]).0.lowercased() == "the slow fox sleeps.")
  // Only the last sentence goes.
  #expect(typed(["Paint the door. Make it blue. Scratch that. Make it red."]).0 == "Paint the door. Make it red.")
  #expect(typed(["Paint the door. Make it blue. Scratch that."]).0 == "Paint the door.")
  // It reaches back to what was said before the pause.
  #expect(typed(["Paint the door blue.", "Scratch that. Paint the wall red."]).0 == "Paint the wall red.")
  let both = typed(["Paint the door blue.", "Scratch that. Stop typing."])
  #expect(both.0 == "" && both.1.last == .doneTyping)
  // Inside a sentence it is text.
  #expect(typed(["Try to scratch that itch with a stick."]).0 == "Try to scratch that itch with a stick.")
}
@Test func askingForSomethingIsNotTheTextItself() {
  func match(_ text: String) -> Dictation.Match {
    Dictation.match(text.split(separator: " ").map(String.init), ended: true)
  }
  for text in [
    "write a prompt asking for three dinner ideas", "write a prompt that asks how the login works",
    "write a prompt asking claude what the weather is like",
  ] {
    #expect(match(text) == .none, "\(text)")
  }
  if case .found(let found) = match("write a prompt asking it to add a footer") {
    #expect(found.start == 6)
  } else {
    Issue.record("asking it to … gives the words")
  }
}

@Test func aMoveEndsDictation() {
  for phrase in [
    "go to claude", "Okay, go to Claude.", "um now open gmail",
    "go to claude and start a new chat",
  ] {
    var ear = ear()
    _ = say(&ear, "type hello there")
    let events = say(&ear, phrase)
    #expect(typed(events) == "", "\(phrase)")
    #expect(events.contains(.doneTyping), "\(phrase)")
    #expect(!ear.typing, "\(phrase)")
  }
}

@Test func aMoveAfterASentenceInTheSameBreath() {
  var ear = ear()
  _ = say(&ear, "type hello there")
  let events = say(&ear, "I sent the report. Go to Claude.")
  #expect(typed(events) == " I sent the report.")
  #expect(events.suffix(2) == [.doneTyping, .command("Go to Claude.", done: [])])
}

@Test func movesInsideASentenceStayText() {
  var ear = ear()
  _ = say(&ear, "type hello there")
  #expect(typed(say(&ear, "I need to go to Claude later.")) == " I need to go to Claude later.")
  #expect(typed(say(&ear, "Done. Open the door.")).hasSuffix("Open the door."))
  #expect(ear.typing)
}

@Test func fillersAreLeftOut() {
  func clean(_ text: String) -> String {
    Filler.strip(text.split(separator: " ").map(String.init), ended: true).joined(separator: " ")
  }
  #expect(clean("Um, the door is, uh, blue.") == "the door is, blue.")
  #expect(clean("It was, like, huge") == "It was huge")
  #expect(clean("It's like really cold um") == "It's like really cold um".replacingOccurrences(of: "like ", with: "").replacingOccurrences(of: " um", with: ""))
  #expect(clean("we should like leave and like the rest") == "we should leave and the rest")
  for keep in [
    "I like it", "it looks like rain", "do it like this", "I, um, like it", "It was like 3 hours", "you should like it",
    "so like I said we should go", "it was like flying", "people like you", "and like the",
  ] {
    #expect(clean(keep).contains("like"), "\(keep)")
  }
}

@Test func fillersNeverReachTheBox() {
  var ear = ear()
  _ = say(&ear, "type hello there")
  let events = say(&ear, "um I was like going home")
  let text = events.reduce("") {
    switch $1 {
    case .text(let more): return $0 + more
    case .fix(let n, let more): return String($0.dropLast(n)) + more
    default: return $0
    }
  }
  #expect(text == " I was going home")
}

/// “Write a prompt that says … and send it”: the ending is for Swoop, by voice and typed.
@Test func theEndingIsAnInstruction() throws {
  var ear = Ear()
  _ = ear.hear("Open Claude and write a prompt that says make the button", at: 1, ended: false)
  _ = ear.hear("Open Claude and write a prompt that says make the button blue and send", at: 2, ended: false)
  let end = ear.hear("Open Claude and write a prompt that says make the button blue and send it.", at: 3, ended: true)
  #expect(end.suffix(2) == [.doneTyping, .yes(.send)])
  let cases: [(String, String, Bool?)] = [
    ("make the button blue and send it", "make the button blue", true),
    ("make the button blue, then send it", "make the button blue", true),
    ("make the button blue. Send it now", "make the button blue.", true),
    ("make the button blue and press enter", "make the button blue", true),
    ("make it blue and send it to Claude", "make it blue", true),
    ("plan my week, and send it when I say so", "plan my week", false),
    ("plan my week but don't send it yet", "plan my week", false),
    ("plan my week but let me see it first", "plan my week", false),
    ("write the memo and send it to Leo", "write the memo and send it to Leo", nil),
    ("tell me how to send it", "tell me how to send it", nil),
    ("add a button to send it", "add a button to send it", nil),
    ("don't send it", "don't send it", nil),
  ]
  for (said, text, send) in cases {
    let words = said.split(separator: " ").map(String.init)
    let last = Dictation.signoff(words)
    #expect(last?.send == send, "\(said)")
    #expect(Dictation.trimmed(words, by: last?.words ?? 0).joined(separator: " ") == text, "\(said)")
  }
  #expect(try Router.route("write a prompt that says summarize my notes and send it") == [.write("summarize my notes", field: "prompt")])
}
/// With the mic on for a while, a sentence has to sound like one for Swoop.
@Test func whatIsMeantForSwoop() {
  for said in [
    "Remind me in 20 minutes to check the oven", "At 5 open Zoom", "set a timer for ten minutes", "keep my Mac awake for two hours", "Approve what ChatGPT asks", "keep approving what my Mac asks", "take me there", "clear the queue",
    "Reply to Maya that I’ll be there and send it", "Reply to Maya", "Text Maya that I’m running late", "Email Tom Reyes that the room changed", "message Anna about the tickets", "Walk me through it", "Reorganize this email", "Swoop, send it", "What are you doing?",
  ] { #expect(Router.addressed(said), "\(said)") }
  for said in [
    "text me when you get home", "email me that later", "message me tomorrow", "reply when you can", "reply to him", "text her that we're late", "text my mom that we're late", "take me home", "keep the change", "set the table please", "clear the table", "remind him to call his mother", "remind me later",
    "at five we have to leave", "in ten minutes we have to go", "stay awake", "don't go to sleep", "approve of what he does", "send it", "delete it", "delete the note about soup", "buy the blue notebook", "he said he will reply to Maya",
  ] { #expect(!Router.addressed(said), "\(said)") }
  for (said, rest) in [
    ("Swoop, send it", "send it"), ("Hey Swoop, delete the note", "delete the note"), ("swoop go on", "go on"), ("Okay Swoop. Forget it", "Forget it"), ("Swoop: open Notes", "open Notes"), ("Swoop, is it raining?", "is it raining?"),
  ] { #expect(Ear.called(said) == rest, "\(said)") }
  for said in ["Swoop", "Swoop should be faster", "swoop is great", "Swoop can’t hear me", "Swoop's icon is blue", "swoop in on it", "I like Swoop, send it", "Swooping, going down", "open Swoop"] { #expect(Ear.called(said) == nil, "\(said)") }
  var ear = Ear()
  _ = say(&ear, "open Notes")
  #expect(say(&ear, "send it to him later") == [.ignored("send it to him later")])
  #expect(say(&ear, "Swoop, send it") == [.yes(.send)] && say(&ear, "Swoop, delete the note about soup") == [.command("delete the note about soup", done: [])])
}

/// A dictated prompt goes when the person is done with it, and never in the middle.
@Test func aDictatedPromptGoesAtTheEnd() {
  func dictate(_ lead: String, _ more: [String] = []) -> (Ear, [Heard]) {
    var ear = Ear { _ in true }
    var events = say(&ear, lead)
    for one in more { events += say(&ear, one) }
    return (ear, events)
  }
  let lead = "write a prompt that says make the button blue"
  // The mic goes off after two pauses.
  var (ear, events) = dictate(lead, ["and add a footer to it"])
  #expect(!events.contains(.goes) && ear.hasPrompt)
  #expect(ear.close() == [.doneTyping, .goes])
  #expect(ear.close() == [] && !ear.typing)
  // They say that they are done, or move on.
  for end in ["done", "that's it", "end prompt"] {
    #expect(dictate(lead, [end]).1.suffix(2) == [.doneTyping, .goes], "\(end)")
  }
  #expect(dictate(lead, ["add a footer done typing"]).1.suffix(2) == [.doneTyping, .goes])
  // “Send it” still sends once.
  #expect(dictate(lead, ["send it"]).1.suffix(2) == [.doneTyping, .yes(.send)])
  // “Stop” is a brake.
  for end in ["stop", "stop typing", "add a footer stop typing"] {
    let all = dictate(lead, [end]).1
    #expect(all.contains(.doneTyping) && !all.contains(.goes), "\(end)")
  }
  // A draft stays, whenever they say so, and those words aren't typed.
  for (first, more) in [
    ("draft a prompt that says make the button blue", []), (lead + " but don't send it yet", []), (lead, ["don't send it yet"]),
    (lead, ["let me see it first"]), (lead, ["leave it as a draft"]), (lead, ["draft it"]), (lead, ["and add a footer but let me see it first"]),
  ] {
    (ear, events) = dictate(first, more)
    #expect(ear.typing && !ear.hasPrompt, "\(first) \(more)")
    #expect(ear.close() == [.doneTyping], "\(first) \(more)")
  }
  let typed = dictate(lead, ["don't send it yet"]).1.reduce(into: "") {
    if case .text(let new) = $1 { $0 += new } else if case .fix(let count, let new) = $1 { $0 = $0.dropLast(count) + new }
  }
  #expect(!typed.lowercased().contains("send"), "\(typed)")
  // Nothing was said for it yet, and other texts wait for “send it” as before.
  (ear, _) = dictate("write a prompt")
  #expect(ear.typing && ear.close() == [.doneTyping])
  (ear, _) = dictate("write a message that says dinner is ready")
  #expect(ear.typing && ear.close() == [.doneTyping])
  // The next one starts over.
  (ear, _) = dictate("draft a prompt that says make the button blue", ["done", "write a prompt that says add a footer"])
  #expect(ear.close() == [.doneTyping, .goes])
  // A box that Swoop opened for a prompt.
  ear = Ear()
  ear.startTyping(prompt: true)
  _ = say(&ear, "make the button blue")
  #expect(ear.close() == [.doneTyping, .goes])
}
