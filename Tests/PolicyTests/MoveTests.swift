import Foundation
import Testing

@testable import Policy

@Test func movesParse() {
  #expect(Move.parse("open Claude") == .open("Claude"))
  #expect(Move.parse("go to claude.ai/settings/usage")
    == .go(URL(string: "https://claude.ai/settings/usage")!))
  #expect(Move.parse("project Off Willow github") == .project("Off Willow", .github))
  #expect(Move.parse("project Vostok") == .project("Vostok", .folder))
  #expect(Move.parse("press 12") == .press(12))
  #expect(Move.parse("point 500 930 Prompt box") == .point(500, 930, "Prompt box"))
  #expect(Move.parse("type 4: Fix this: now") == .type("Fix this: now", into: 4))
  #expect(Move.parse("type here: hello") == .type("hello", into: nil))
  #expect(Move.parse("rewrite 4: Dear Sam: hi") == .rewrite("Dear Sam: hi", into: 4))
  #expect(Move.parse("rewrite here: hello") == .rewrite("hello", into: nil))
  #expect(Move.parse("rewrite: hello") == .rewrite("hello", into: nil) && Move.parse("rewrite this") == nil)
  #expect(Move.parse("learn Signs off with Best Regards") == .learn("Signs off with Best Regards"))
  #expect(Move.parse("learn") == nil && Move.parse("learn " + String(repeating: "a", count: 201)) == nil)
  #expect(Move.parse("listen") == .listen(nil) && Move.parse("listen 3") == .listen(3))
  #expect(Move.parse("menu File > New Tab") == .menu(["File", "New Tab"]))
  #expect(Move.parse("scroll down 3") == .scroll(0, -3))
  #expect(Move.parse("send") == .send(nil) && Move.parse("delete 7") == .delete(7))
  #expect(Move.parse("remember Words: Claude · also: klod") == .keep("Words", "Claude · also: klod"))
  for bad in [
    "", "run", "improve", "go http://x.com", "go file:///etc", "point 5000 1 x", "press Send",
    "type hello", "key cmd+foo", "menu File", "shell ls",
  ] { #expect(Move.parse(bad) == nil, "\(bad)") }
}

@Test func plansParseWhileArriving() {
  let reply = #"{"do":["open Claude","type here: Say \"hi\" twice"],"say":"On it.","more":true}"#
  let plan = Plan(reply)
  #expect(plan?.moves == [.open("Claude"), .type("Say \"hi\" twice", into: nil)])
  #expect(plan?.more == true && plan?.say == "On it.")
  #expect(Plan.ready(in: String(reply.prefix(12))).isEmpty)
  #expect(Plan.ready(in: String(reply.prefix(24))) == [.open("Claude")])
  #expect(Plan.ready(in: reply).count == 2)
  #expect(Plan("```json\n{\"do\":[],\"say\":\"Paris.\"}\n```")?.say == "Paris.")
  #expect(Plan("Paris.")?.say == "Paris.")
  #expect(Plan(#"{"do":["fly away","open Notes"]}"#)?.unknown == ["fly away"])
  #expect(Plan(#"{"do":["look"]}"#)?.more == true)
  #expect(Plan("{broken") == nil)
}

@Test func keysAreSortedByRisk() {
  func care(_ key: String, field: Bool = false, search: Bool = false) -> Key.Care? {
    Key(key)?.care(inField: field, searching: search)
  }
  #expect(care("cmd+n") == .free && care("cmd+shift+t") == .free && care("escape") == .free)
  // Return sends messages, so outside a search box it waits for “send it”.
  #expect(care("return", field: true) == .send && care("cmd+return", field: true) == .send)
  #expect(care("return", field: true, search: true) == .free)
  #expect(care("cmd+return", field: true, search: true) == .send)
  #expect(care("delete") == .delete && care("cmd+delete") == .delete)
  // Locking, logging out and force quitting need the user to have asked for it.
  #expect(care("ctrl+cmd+q") == .act(.power) && care("cmd+opt+escape") == .act(.power) && care("cmd+shift+q") == .act(.sign))
  #expect(care("cmd+s") == .free && care("ctrl+up") == .free && care("cmd+q") == .asked(["quit", "close"]))
  // A bare letter can archive a mail, so it has to be asked for.
  if case .asked(let words) = care("e") { #expect(words.contains("press")) } else { Issue.record("letters must be asked for") }
  if case .asked(let words) = care("cmd+v") { #expect(words.contains("paste")) } else { Issue.record("paste must be asked for") }
  #expect(Key("cmd+shift+t")?.title == "⇧⌘T" && Key("hyper+x") == nil)
}

@Test func pagesTheBrainMayOpen() throws {
  func may(_ url: String, _ said: String = "") throws -> Bool {
    Move.mayVisit(try #require(URL(string: url)), said: said, known: ["canvas.example.edu"])
  }
  #expect(try may("https://claude.ai/settings/usage"))
  #expect(try may("https://canvas.example.edu/courses"))
  #expect(try may("https://www.nytimes.com", "go to NY Times"))
  #expect(try !may("https://evil.example/?q=inbox", "read my inbox"))
  #expect(try may("https://www.smalltownnews.com", "go to small town news"))
  #expect(try !may("https://www.smalltownnews.com/?q=secret", "go to small town news"))
}

@Test func riskyButtonsNeedMoreThanAPress() {
  func care(_ label: String, _ bundle: String = "com.apple.Notes") -> ActionPolicy.Care {
    ActionPolicy.care(Control(1, "AXButton", label), in: bundle)
  }
  #expect(care("New Note") == .open)
  #expect(care("Close") == .named && care("Done") == .named)
  #expect(care("Send") == .confirm && care("Delete Note") == .confirm)
  for label in ["Buy now", "Sign in", "Install", "Allow", "Accept all"] {
    #expect(care(label) == .confirm && care(label, "com.google.Chrome") == .confirm, "\(label)")
  }
  for label in ["Enter password", "Show password", "Copy verification code", "Use passkey", "View recovery code"] {
    #expect(ActionPolicy.care(label: label) == .never, "\(label)")
  }
  #expect(ActionPolicy.care(label: "Forgot password?") != .never)
  #expect(Deed.of("Move to Trash")?.assent == .delete && Deed.of("Send")?.assent == .send)
}

@Test func dictationOpensTheNamedApp() throws {
  func match(_ text: String) -> Dictation? {
    if case .found(let found) = Dictation.match(text.split(separator: " ").map(String.init), ended: true) {
      return found
    }
    return nil
  }
  #expect(match("Write a prompt in my current Claude.")?.app == "claude")
  #expect(match("write a prompt in Claude that says fix the login")?.app == "claude")
  #expect(match("write a message in chat gpt that says hello")?.app == "chatgpt")
  #expect(match("write a prompt that says hello in Claude")?.app == nil)
  #expect(match("write a note in here that says hi")?.app == nil)
  #expect(
    try Router.route("write a prompt in Claude that says fix the login")
      == [.app("claude"), .write("fix the login", field: "prompt")])
}

@Test func sentencesInOneBreathAreSeparateSteps() throws {
  #expect(
    try Router.route("Open ChatGPT. Open Messages. Scroll down.", spoken: true)
      == [.app("ChatGPT"), .app("Messages."), .action(.scroll(-1))]
      || Router.route("Open ChatGPT. Open Messages. Scroll down.", spoken: true).count == 3)
}

@Test func spokenYesAndMurmurs() {
  var ear = Ear()
  #expect(ear.hear("Yeah.", at: 1, ended: true) == [.ignored("Yeah.")])
  #expect(ear.hear("Send it.", at: 2, ended: true) == [.yes(.send)])
  ear.attend()
  #expect(ear.hear("Yes, delete it.", at: 3, ended: true) == [.yes(.delete)])
  ear.attend()
  #expect(ear.hear("Go ahead.", at: 3.5, ended: true) == [.yes(.act)])
  // While typing, “send it” on its own finishes and asks to send.
  ear.startTyping()
  #expect(ear.hear("Hello there.", at: 4, ended: true) == [.text("Hello there."), .pause])
  #expect(ear.hear("Send it.", at: 5, ended: true) == [.doneTyping, .yes(.send)])
  #expect(!ear.typing)
}

@Test func foldersAndFilesOpenButNotPrograms() {
  let home = FileManager.default.homeDirectoryForCurrentUser.path
  func opens(_ path: String) -> Bool { ActionPolicy.opens(URL(fileURLWithPath: path)) }
  #expect(opens(home + "/Documents/Projects/Off Willow"))
  #expect(opens(home + "/Documents/Vault/Note.md"))
  #expect(!opens("/etc") && !opens(home + "/.ssh") && !opens(home + "/Downloads/x.app"))
  #expect(!opens(home + "/Library/Keychains") && !opens(home + "/run.command"))
  #expect(opens(home + "/Downloads/syllabus.pdf") && !opens(home + "/Documents/server.pem"))
}

@Test func newActionsPassTheSameGate() throws {
  func decide(_ action: SwoopAction, explicit: Bool = false) -> ActionPolicy.Decision {
    ActionPolicy.decide(action, bundle: "com.apple.Notes", explicit: explicit, quick: true)
  }
  #expect(decide(.key(try #require(Key("cmd+n")))) == .review)
  #expect(decide(.key(try #require(Key("cmd+delete")))) == .review)
  #expect(decide(.send) == .confirm)
  #expect(decide(.click("New Note")) == .review && decide(.click("Close")) == .blocked)
  #expect(decide(.click("Delete note")) == .confirm && decide(.click("Buy")) == .confirm)
  #expect(decide(.pick(["File", "New Note"])) == .review)
  #expect(decide(.pick(["File", "Export", "Delete"])) == .confirm)
  #expect(decide(.pick(["Apple", "Shut Down"])) == .confirm)
  #expect(ActionPolicy.decide(.send, bundle: "com.apple.Terminal", explicit: true, quick: true) == .confirm)
  #expect(ActionPolicy.decide(.send, bundle: "com.apple.Passwords", explicit: true, quick: true) == .blocked)
}

@Test func misheardCorrectionsTeachNothing() {
  let names: Set<String> = ["chatgpt", "claude", "chrome", "gmail", "notes"]
  func teaches(_ said: String, _ command: String) -> Bool {
    Lessons.teaches(said, command) { names.contains(Rules.normal($0)) }
  }
  // “Claude” can be heard as “cloud”.
  #expect(!teaches("open chatgpt", "go to cloud instead"))
  #expect(!teaches("open chatgpt", "open Claude"))
  #expect(!teaches("scroll down", "open Claude"))
  #expect(teaches("open my brain", "open Claude"))
  #expect(!teaches("open my brain", "open blimp"))
}

@Test func leavesADraftWhenToldNotToSend() {
  for text in [
    "write an email to maya but don't send it", "Draft a reply, do not send it.", "fill it in without sending it",
    "write it as a draft", "Don’t post that yet",
  ] { #expect(Consent.read(text).verdict == .hold, "\(text)") }
  for text in ["reply to maya and send it", "write a note about the send button", "tell him I don't know and send it"] {
    #expect(Consent.read(text).verdict != .hold, "\(text)")
  }
  #expect(ActionPolicy.routine("Reply") && ActionPolicy.routine("Save") && ActionPolicy.routine("Done"))
  for label in ["Save and pay", "Continue", "OK", "Reply and send", "Save password", "Close account"] {
    #expect(!ActionPolicy.routine(label), "\(label)")
  }
}

@Test func bigSitesAreFineAndLookalikesAreNot() {
  func may(_ text: String) -> Bool { Move.mayVisit(URL(string: text)!, said: "find me a flight", known: []) }
  #expect(may("https://www.kayak.com/flights/DEN-SEA/2027-01-01?sort=price_a"))
  #expect(may("https://en.wikipedia.org/wiki/Boston") && may("https://weather.com/today"))
  for text in [
    "https://kayak.com.example.net/x", "https://notkayak.com/", "https://evil.example/?q=secret",
    "http://www.kayak.com/", "https://com/",
  ] { #expect(!may(text), "\(text)") }
}

@Test func findsTheRowThatWasMeant() {
  let list = [
    Control(1, "AXButton", "Compose"), Control(2, "AXRow", "Maya Chen, Trip report draft, 9:14 PM"),
    Control(3, "AXStaticText", "Maya Chen"), Control(4, "AXRow", "Travel Office, Room choice dates"),
    Control(5, "AXRow", "Chess club, Room change"),
  ]
  #expect(Rules.row("the one from maya", in: list) == 2)
  #expect(Rules.row("the email about room choice", in: list) == 4)
  // Two rows mention a room, and nothing mentions a dentist.
  #expect(Rules.row("the one about the room", in: list) == nil)
  #expect(Rules.row("the one from the dentist", in: list) == nil && Rules.row("the one", in: list) == nil)
}

@Test func subjectsAndHeadlinesAreNotButtons() {
  func click(_ role: String, _ label: String) -> ActionPolicy.Decision {
    ActionPolicy.decide(
      .click(label), bundle: "com.google.Chrome", controls: [Control(1, role, label)], explicit: true, quick: true)
  }
  #expect(click("AXRow", "GitHub, Build passed, 4:40 PM") == .review)
  #expect(click("AXStaticText", "Payment received for room deposit, Tuesday") == .review)
  // Short text can be a button without a role.
  #expect(click("AXStaticText", "Pay now") == .confirm && click("AXStaticText", "Send") == .confirm)
  func link(_ label: String) -> ActionPolicy.Care {
    ActionPolicy.care(Control(1, "AXLink", label), in: "com.google.Chrome")
  }
  #expect(link("How to build a bookshelf in one weekend") == .open)
  #expect(link("Click here to install the update now") == .confirm && link("Transfer") == .confirm)
  #expect(link("Unsubscribe from all of these emails now") != .open)
}

@Test func offlineRowsMatchTheNameAndNotTheVerb() {
  let inbox = [
    Control(1, "AXLink", "Sent"),
    Control(2, "AXRow", "Maya Chen, Trip report draft, 9:14 PM"),
    Control(3, "AXRow", "GitHub, Build passed, 4:40 PM"),
  ]
  #expect(Rules.row("whatever maya sent me", in: inbox) == 2)
  #expect(Rules.row("the one from GitHub", in: inbox) == 3)
  // Nothing but filler names no row.
  #expect(Rules.row("sent", in: inbox) == nil)
}

@Test func aBigWindowStillShowsItsWords() {
  let controls = (0..<400).map { "\($0) button Archive message number \($0) · middle right" }
  let side = (400..<440).map { "\($0) text Label \($0) in the side bar · top left" }
  let mail = (440..<470).map { "\($0) text Sentence \($0) of the email the user asked about · middle" }
  let shown = Thinking.fit(controls: controls, texts: side + mail)
  #expect(shown.reduce(0) { $0 + $1.count + 1 } < 11_200)
  #expect(mail.allSatisfy(shown.contains))
  #expect(shown.contains(controls[0]) && shown.last?.hasPrefix("(More") == true)
  // Everything fits in a small one, in order.
  #expect(Thinking.fit(controls: ["1 button A · top"], texts: ["2 text B · middle"]) == ["1 button A · top", "2 text B · middle"])
}

@Test func textFurtherDownIsShortened() {
  #expect(Thinking.further(["One", "One", "Two"]) == "One\nTwo")
  #expect(Thinking.further([]) == "")
  #expect(Thinking.further((0..<500).map { "Sentence number \($0)" }).count <= 4000)
}

/// An hour after a request, these are for somebody in the room.
@Test func aYesInTheRoomIsNone() {
  var ear = Ear()
  // The first sentence after the mic went on has time.
  ear.rest()
  #expect(ear.hear("Open Zoom.", at: 1, ended: true) == [.command("Open Zoom.", done: [])])
  let yes = ["Send it.", "Send that.", "Submit.", "Press enter.", "Delete it.", "Go ahead."]
  for said in yes { #expect(ear.hear(said, at: 3600, ended: true) == [.ignored(said)], "\(said)") }
  // Right after a request they count, and no longer once nothing followed.
  ear.attend()
  ear.rest()
  for said in yes + ["Delete the note about soup."] { #expect(ear.hear(said, at: 3700, ended: true) == [.ignored(said)], "\(said)") }
  ear.attend()
  #expect(ear.hear("Send it.", at: 3800, ended: true) == [.yes(.send)])
  // What Swoop wrote and still waits, and what is running.
  ear.hasDraft = true
  #expect(ear.hear("Send it.", at: 3900, ended: true) == [.yes(.send)] && ear.hear("Delete it.", at: 3901, ended: true) == [.ignored("Delete it.")])
  ear.hasDraft = false
  ear.isWorking = true
  #expect(ear.hear("Send it.", at: 4000, ended: true) == [.yes(.send)])
  ear.isWorking = false
  ear.rest()
  #expect(ear.hear("Swoop, send it.", at: 4100, ended: true) != [.ignored("Swoop, send it.")])
  for said in ["In Terminal, run git status.", "Chat with support here and get me a refund.", "My last name is spelled K-O-R-S-E-N-D-I.", "Ask me before each step.", "Only listen to my voice."] {
    ear.rest()
    #expect(ear.hear(said, at: 4200, ended: true) != [.ignored(said)], "\(said)")
  }
}

@Test func shiftReturnStartsALineAndNeverSends() {
  let key = Key("shift+return")
  #expect(key?.care(inField: true, searching: false, lines: true) == .free)
  // Where it isn't known to start a line, it still counts as Return.
  #expect(key?.care(inField: true, searching: false) == .send && key?.care(inField: false, searching: false) == .send)
  for other in ["return", "cmd+return", "cmd+shift+return", "ctrl+return"] {
    #expect(Key(other)?.care(inField: true, searching: false, lines: true) == .send, "\(other)")
  }
}

@Test func writtenLineBreaksBecomeRealOnes() {
  #expect(ActionPolicy.broken(#"Do these:\n\n- One\n- Two"#) == "Do these:\n\n- One\n- Two")
  // With real line breaks around it, or in quotes or code, it is meant as it is.
  for same in ["One\n\\n is a line break", #"print("a\nb")"#, #"Split it at `\n` please"#, #"C:\new\notes"#, #"a\\nb"#, "plain"] {
    #expect(ActionPolicy.broken(same) == same, "\(same)")
  }
  guard case .type(let text, _)? = Plan(#"{"do":["type here: A:\n\n- One\n- Two","send"]}"#)?.moves.first else { return #expect(Bool(false)) }
  #expect(text == "A:\n\n- One\n- Two")
}

@Test func listsGoOnWithShiftReturn() {
  func after(_ text: String, at place: Int? = nil) -> String {
    let edit = ListLine.broken(text, at: NSRange(location: place ?? (text as NSString).length, length: 0))
    return (text as NSString).replacingCharacters(in: edit.range, with: edit.text)
  }
  #expect(after("Buy milk") == "Buy milk\n")
  #expect(after("To do:\n- Milk") == "To do:\n- Milk\n- ")
  #expect(after("To do:\n- Milk\n- ") == "To do:\n- Milk\n")
  #expect(after("9. Nine") == "9. Nine\n10. " && after("  2) Two") == "  2) Two\n  3) ")
  #expect(after("- [x] Done") == "- [x] Done\n- [ ] ")
  // In the middle of a line the rest moves down, and a number or a dash in a sentence is no list.
  #expect(after("- Milk eggs", at: 6) == "- Milk\n-  eggs")
  #expect(after("2026 was good") == "2026 was good\n" && after("-5 degrees") == "-5 degrees\n" && after("- Milk", at: 0) == "\n- Milk")
}
