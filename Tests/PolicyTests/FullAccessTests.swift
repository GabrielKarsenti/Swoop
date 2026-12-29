import Foundation
import Testing

@testable import Policy

private let deeds = [Control(1, "button", "Send"), Control(2, "button", "Delete Account"), Control(3, "button", "Buy now"), Control(4, "button", "Sign Out"), Control(5, "textfield", "Password")]

@Test func fullAccessNeverRefusesAStepForWhatItIs() {
  Access.$trial.withValue(.full) {
    #expect(FullAccess.isOn)
    for one in deeds.prefix(4) {
      let decision = ActionPolicy.decide(.press(one.id), bundle: "com.example.App", controls: deeds, explicit: false, quick: false)
      #expect(decision.disposition(autoApprove: true) != .blocked, "\(one.label)")
    }
    for action in [SwoopAction.send, .insert("hi"), .click("Erase All Content"), .pick(["File", "Move to Trash"])] {
      #expect(ActionPolicy.decide(action, bundle: "com.example.App", controls: deeds, explicit: false, quick: false).disposition(autoApprove: true) != .blocked, "\(action)")
    }
    // It still has to be there, once.
    #expect(ActionPolicy.decide(.press(99), bundle: "com.example.App", controls: deeds, explicit: false, quick: false).disposition(autoApprove: true) == .blocked)
  }
}
@Test func onlyEverySwitchIsFullAccess() {
  for one in [Access(), .freely, Access.full.subtracting(.prompts), Access.full.subtracting(.secrets)] {
    Access.$trial.withValue(one) { #expect(!FullAccess.isOn) }
  }
}
@Test func theRulesNameCommandsOnlyWithFullAccess() {
  for text in ["run COMMAND", "improve TEXT"] {
    #expect(Thinking.rules(.full).contains(text) && !Thinking.rules([]).contains(text), "\(text)")
  }
  #expect(Thinking.rules(.full).contains("never ask for permission"))
  for rules in [Thinking.rules([]), Thinking.rules(.full), Thinking.rules(.passwordBoxes)] {
    for left in ["SETTINGS", "EXTRA", "OWNCODE", "DOING", "PASSWORDS"] { #expect(!rules.contains(left), "\(left)") }
    #expect(rules.count < 14_400)
  }
}
@Test func commandsAndNamedStepsParse() {
  #expect(Move.parse("run ls -la ~/Desktop | wc -l") == .run("ls -la ~/Desktop | wc -l"))
  #expect(Move.parse("improve Show the date in the menu bar") == .improve("Show the date in the menu bar"))
  #expect(Move.parse("run COMMAND ls ~") == .run("ls ~") && Move.parse("run COMMAND") == nil)
  // What it prints isn't known yet, so an answer with it is a guess.
  let plan = Plan(#"{"do":["run ls ~ | wc -l"],"say":"There are 12.","more":false}"#)
  #expect(plan?.more == true && plan?.say == "")
  #expect(Move.parse("press 11 Lab Safety") == .press(11, "Lab Safety") && Move.parse("press 4: \"Send\"") == .press(4, "Send"))
  #expect(Move.parse("delete 7 Old note") == .delete(7, "Old note") && Move.parse("delete") == .delete(nil))
}
@Test func otherAppsGetNoCommands() {
  for step in [Move.run("ls"), .improve("anything")] { #expect(Visitor.refuses(step) != nil, "\(step)") }
  // Also one the person trusts can't have Swoop's own code changed.
  Visitor.$trialTrust.withValue(true) {
    // Its own shell is where another app runs commands. Through Swoop it could answer its own questions.
    #expect(Visitor.refuses(Move.run("ls")) != nil && Visitor.refuses(Move.improve("anything")) != nil)
  }
}
@Test func onlyTheirOwnWordsHoldAStep() {
  for said in ["write to Maya, don't send it yet", "delete the note but let me see it first", "draft a reply to Maya"] { #expect(Consent.holds(said), "\(said)") }
  for said in ["text Maya hi", "delete the note", "buy it", "draft a reply\nok send it"] { #expect(!Consent.holds(said), "\(said)") }
}
@Test func aNameSettlesAWrongNumber() {
  let list = [Control(3, "button", "Cancel"), Control(11, "row", "Fire Drill"), Control(12, "row", "Lab Safety, Ms. Ortiz"), Control(13, "row", "Lunch")]
  #expect(Listed.settle(11, "Lab Safety", in: list) == 12)
  #expect(Listed.settle(12, "Lab Safety", in: list) == 12)
  #expect(Listed.settle(11, nil, in: list) == 11 && Listed.settle(11, "Something else", in: list) == 11)
  // Two with that name: the number counts.
  let twins = [Control(1, "row", "Report"), Control(2, "row", "Report"), Control(3, "row", "Notes")]
  #expect(Listed.settle(3, "Report", in: twins) == 3)
  #expect(!Listed.isCalled(3, "Report", in: twins) && Listed.isCalled(1, "Report", in: twins) && Listed.isCalled(3, nil, in: twins))
}
@Test func aConditionOrADraftFolderIsNoHold() {
  for said in ["delete the promo email if it's from Groupon", "buy it if it's under ten dollars", "check the total before you pay"] {
    #expect(!Consent.holds(said, sends: false), "\(said)")
  }
  for said in ["delete the emails in my drafts", "delete everything in my drafts", "get rid of that draft"] {
    #expect(!Consent.holds(said, sends: false) && !Consent.waits(said), "\(said)")
  }
  #expect(Consent.waits("delete the promo email if it's from Groupon"))
  // Only sending waits here. The rest of the request goes on.
  #expect(Consent.holds("delete the old draft, write a new one to Maya and don't send it"))
  #expect(!Consent.holds("delete the old draft, write a new one to Maya and don't send it", sends: false))
}
@Test func aYesEndsAHold() {
  for said in ["delete the note but let me see it first\nok delete it", "delete the note but let me see it first\nyes, go ahead", "delete it, wait\nlooks good"] {
    #expect(!Consent.holds(said, sends: false), "\(said)")
  }
  for said in ["delete the note but let me see it first\nthe one from Tuesday", "delete the note\nno wait", "show me the total before you pay"] {
    #expect(Consent.holds(said, sends: false), "\(said)")
  }
}
@Test func theReminderFitsTheRequest() {
  for said in ["tell me a joke", "tell me what this email says", "tell me when the download is done", "email from Maya, what does it say", "text box is too small", "send it if it's under ten dollars"] {
    #expect(!Reminder.line(for: said).contains("use send"), "\(said)")
  }
  for said in ["send the draft to Dana", "open the draft", "delete the draft"] { #expect(!Reminder.line(for: said).contains("no send"), "\(said)") }
  for said in ["tell Leo I'm late", "text Ben the game starts at 7", "email Dana the plan", "send the draft to Dana"] { #expect(Reminder.line(for: said).contains("use send"), "\(said)") }
  for said in ["draft a reply to Maya", "write to Dana, don't send it"] { #expect(Reminder.line(for: said).contains("no send"), "\(said)") }
}
@Test func theVerySameNameWins() {
  let list = [Control(3, "row", "New session"), Control(8, "row", "New session in Budget"), Control(9, "row", "Copy"), Control(10, "row", "Copy")]
  #expect(Listed.settle(3, "New session in Budget", in: list) == 8 && Listed.settle(8, "New session", in: list) == 3)
  #expect(Listed.settle(10, "Copy", in: list) == 10)
}
@Test func onlyPlainReadingCountsAsLooking() {
  for command in ["ls ~/Documents | wc -l", "du -sh ~/Downloads 2>/dev/null", "git status", "defaults read com.apple.dock", "find ~ -name '*.pdf'"] { #expect(ShellCommand.onlyLooks(command), "\(command)") }
  for command in ["rm -rf x", "ls > list.txt", "find . -name x -delete", "git push", "echo $(rm x)", "cat a; mv a b", "defaults write a b c", "sort -o a b", ""] { #expect(!ShellCommand.onlyLooks(command), "\(command)") }
}

@Test func aCorrectionLeavesTheWordInsteadOut() {
  func request(_ kind: String, _ text: String) -> String? { Interjection(#"{"kind":"\#(kind)","request":"\#(text)","answer":""}"#)?.request }
  #expect(request("change", "text Nora that I'm outside instead") == "text Nora that I'm outside")
  #expect(request("change", "open Notes, instead.") == "open Notes.")
  #expect(request("change", "use Chrome instead of Safari") == "use Chrome instead of Safari")
  #expect(request("queue", "text Nora I'll take the bus instead") == "text Nora I'll take the bus instead")
}

@Test func theSameStepOnTheSameScreenIsNoticed() {
  var circles = Circles()
  let click = ["did: Click “Room choice”"]
  circles.look(after: click, screen: "A")
  #expect(circles.times == 0)
  circles.look(after: click, screen: "A")
  #expect(circles.times == 1)
  // Something changed, as with “Next” in a player.
  circles.look(after: click, screen: "B")
  #expect(circles.times == 0)
  // To and fro is a circle too.
  circles.look(after: click, screen: "A")
  #expect(circles.times == 2)
  // Only looking isn't a step.
  circles.look(after: [], screen: "A")
  #expect(circles.times == 0)
  #expect(Reminder.line(for: "open notes", repeats: true).contains("changed nothing"))
}
@Test func openingSomethingIsDoneOnceItShows() {
  for said in ["open the email from the Travel Office", "Show me the newest email", "can you pull up my inbox"] {
    #expect(Reminder.line(for: said, turn: 2).contains("only want it opened"), "\(said)")
    #expect(!Reminder.line(for: said).contains("only want it opened"), "\(said)")
  }
  for said in ["open notes and write a list", "open the email from Leo, then reply", "show me how to export this", "text Ben hi"] {
    #expect(!Reminder.line(for: said, turn: 2).contains("only want it opened"), "\(said)")
  }
  #expect(!Reminder.line(for: "open notes", failed: "FAILED: Open Notes. No", turn: 2).contains("only want it opened"))
}
@Test func aStatedNumberIsComparedBeforeOrdering() {
  for said in ["buy one of these lamps", "order 3 pizzas", "book two seats"] {
    #expect(Reminder.line(for: said).contains("how many they want"), "\(said)")
  }
  for said in ["buy this for me", "buy the lamp", "order these shoes"] {
    #expect(!Reminder.line(for: said).contains("how many they want"), "\(said)")
  }
}
