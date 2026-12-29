import Foundation
import Testing

@testable import Policy

/// Full access never holds a step back, except for “don't send it yet” and “let me see it first”.
private func full<T>(_ body: () -> T) -> T { Access.$trial.withValue(.full) { body() } }

/// What was really said when Swoop held steps back with full access on.
private let blocked = [
  "No, stop holding it back. Just go ahead and do everything one by one. Do not ask me for anything, and then stay awake during the night once that like you've sent everything or started doing everything to like auto approve everything and make sure everything gets done and then run checks at the end to make sure that everything happened and if anything didn't happen I want you to send me an email or no not send me an email just put in the to-dos of like what needs still needs to get done",
  "No, work around it. Just send it and then keep going with everything else.",
  "Continue with everything and don’t stop until you’re done and don’t ask me for anything - you’re on your own - I say yes to everything you do",
  "I don’t have to say send it - send it - send a prompt to swoop telling it that on full access it never asks me anything",
  "Make sure you complete everything I asked you to do and like don't sit around watching anything. Just get everything going or at least cue everything.",
]

@Test func theirRealWordsHoldNothingBack() {
  for said in blocked {
    for sends in [true, false] { #expect(!full { Consent.keepsBack(said, sends: sends) }, "\(said.prefix(60))") }
    #expect(!full { Reminder.line(for: said) }.contains("no send"), "\(said.prefix(60))")
    // The same words after something that was held, too.
    #expect(!full { Consent.keepsBack("write to Maya but let me see it first\n" + said) }, "\(said.prefix(60))")
  }
}
@Test func wordsAboutNotAskingAreNoHold() {
  for said in [
    "text Maya hi and don't ask me", "tell Claude to fix the tests and don't ask me anything", "stop holding it back", "stop asking me", "don't wait for me",
    "do it without asking me", "you don't have to ask me first", "no need to check with me first", "never ask me before you send something",
    "don't wait until I say send it", "keep my Mac awake until I say so", "keep going until I tell you to stop", "why didn't you send it", "don't send it to Sam, send it to Maya", "don't send it twice", "why don't you send it",
    "I never said not to send it", "don't forget to send it", "send me the first email", "show me the first email", "show me the weather first, then text Maya",
    "open the page, wait, and press Download", "read it out and then stop", "don't send me an email", "ask Claude to show me the plan first",
    "tell Claude to build it and not commit until I say so", "text Maya that I'll check it first", "delete the draft", "send the draft to Dana",
    "draft a reply and send it", "text Leo wait for me", "tell Maya not to send it yet", "Okay", "continue", "no",
  ] {
    #expect(!full { Consent.keepsBack(said) }, "\(said)")
  }
}
@Test func theirOwnDontSendYetStillHolds() {
  for said in [
    "write to Maya, don't send it yet", "write to Maya but don't send it", "text Maya I'm late but let me see it first", "draft a reply to Maya",
    "write a prompt for Claude that asks for a plan, don't send it yet", "tell Claude to fix the tests but don't send it yet", "write it and show me first",
    "write it, show it to me before you send it", "write the email and wait until I say send it", "don't send anything until I say so", "send it when I say so",
    "write to Dana without sending it", "write it but hold off on sending it", "I want to read it first", "write to Maya, not yet", "hold it", "wait",
    "write the email, don't send it without asking me", "text Maya that I'm late, just a draft", "ask me before you send it", "run it by me first",
    "write here but dont send what we talked about", "give me something short but dont send it off", "Don't send the, uh, Claude message until I say so.",
    "stop asking me about everything, but don't send this one yet",
  ] {
    #expect(full { Consent.keepsBack(said) }, "\(said)")
  }
  for said in ["delete the note but let me see it first", "show me the total before you pay", "don't delete it until I say so", "don't buy it yet"] {
    #expect(full { Consent.keepsBack(said, sends: false) }, "\(said)")
  }
  // Sending is all that waits.
  #expect(!full { Consent.keepsBack("delete the old note, write to Maya and don't send it", sends: false) })
}
@Test func newerWordsDecide() {
  let first = "write to Maya but let me see it first\n"
  for next in ["ok", "send it", "go ahead", "looks good", "stop holding it back", "yes, send it", "do it", "carry on with the rest"] { #expect(!full { Consent.keepsBack(first + next) }, "\(next)") }
  for next in ["make it shorter", "the one from Tuesday", "add a greeting"] { #expect(full { Consent.keepsBack(first + next) }, "\(next)") }
  #expect(full { Consent.keepsBack("send it to Maya\nwait, don't send it") })
}
@Test func aPromptGoesRightAwayWithFullAccess() {
  for said in ["write a prompt that asks for a summary", "tell Claude to fix the tests and don't ask me anything", "write a prompt to clean this up, stop holding it back"] {
    #expect(full { Consent.sendsPrompt(said) && Consent.sendsTyped(said) }, "\(said)")
  }
  for said in ["write a prompt that asks for a summary, don't send it yet", "type hello in the box", "send it if it rains"] { #expect(!full { Consent.sendsTyped(said) }, "\(said)") }
}
@Test func withoutFullAccessTheOlderRulesStay() {
  Access.$trial.withValue([]) {
    #expect(Consent.keepsBack("write to Maya, not yet") && !Consent.sendsTyped("write to Maya, not yet"))
    #expect(Consent.waits("delete the promo email if it's from Groupon"))
    #expect(Thinking.rules([]).contains("ask TEXT") && Thinking.rules([]).contains("use ask"))
  }
}
@Test func theBrainIsToldNotToAsk() {
  let rules = Thinking.rules(.full)
  #expect(!rules.contains("ask TEXT") && !rules.contains("use ask") && !rules.contains("Ask one short question"))
  for left in ["UNCLEAR", "ASKING", "MISSING"] { for rules in [rules, Thinking.rules([])] { #expect(!rules.contains(left), "\(left)") } }
}
@Test func theBrainCanKeepTheMacAwake() {
  #expect(Move.parse("awake") == .awake(.keep(AwakeRule())) && Move.parse("awake off") == .awake(.allow))
  if case .awake(.keep(let rule)) = Move.parse("awake for 3 hours") { #expect(rule.until != nil) } else { Issue.record("no rule") }
  if case .awake(.keep(let rule)) = Move.parse("awake until claude is done") { #expect(rule.whenDone) } else { Issue.record("no rule") }
  for text in ["awake for 2 hours then sleep", "awake sometimes"] { #expect(Move.parse(text) == nil, "\(text)") }
  #expect(AwakeWish.isNamed(in: blocked[0]) && !AwakeWish.isNamed(in: "text Maya hi"))
  #expect(Visitor.refuses(Move.awake(.allow)) != nil)
  #expect(full { Reminder.line(for: blocked[0]) }.contains("use awake"))
}
