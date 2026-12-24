import Foundation
import Testing

@testable import Policy

@Test func feedbackIsRecognizedTypedOrSpoken() {
  for text in [
    "when I say inbox, open my gmail inbox", "When I say inbox open my gmail inbox",
    "whenever I say \"inbox\" I mean open my gmail inbox.",
    "remember that when I say inbox, you should open my gmail inbox",
    "by inbox I mean open my gmail inbox",
  ] {
    #expect(Feedback.parse(text) == .shortcut("inbox", "open my gmail inbox"), "\(text)")
  }
  for text in [
    "no, I meant open gmail", "no I meant open gmail", "I meant open gmail",
    "That's wrong. I wanted you to open gmail", "no no I said open gmail",
    "that’s not what I meant, I meant open gmail", "no, open gmail", "hey swoop no I meant open gmail",
  ] {
    #expect(Feedback.parse(text) == .correction("open gmail"), "\(text)")
  }
  for text in [
    "that was wrong", "next time use safari", "you should have opened safari",
    "don't do that again", "that didn't work", "that was perfect",
  ] {
    #expect(Feedback.parse(text) == .note(text, last: true), "\(text)")
  }
  #expect(Feedback.parse("remember that I use Fusion for CAD") == .note("I use Fusion for CAD", last: false))
  #expect(Feedback.parse("always keep answers short") == .note("always keep answers short", last: false))
  #expect(Feedback.parse("what have you learned?") == .recall)
  #expect(Feedback.parse("forget that") == .forget)
}

@Test func feedbackIsActedOnUnlessItIsPraise() {
  for text in ["That worked", "that was perfect!", "Nice job.", "good job, thanks"] { #expect(Feedback.praises(text), "\(text)") }
  for text in ["No, that's not how I sign off", "you should have opened safari", "that didn't work", "that was wrong"] {
    #expect(!Feedback.praises(text), "\(text)")
  }
  for text in ["Next time use safari", "You should be able to do that yourself.", "don’t do that again"] {
    #expect(Feedback.lasting(text), "\(text)")
  }
  for text in ["No, don't do it there.", "that was wrong", "No, the other one"] { #expect(!Feedback.lasting(text), "\(text)") }
}

@Test func onlyQuestionsRememberTheirPage() {
  for text in [
    "How much usage do I have left?", "What's due this week", "Can you check my balance", "Tell me when the exam is",
    "Swoop, where are my grades?", "is the library open",
  ] { #expect(Lessons.asks(text), "\(text)") }
  for text in [
    "Yep, but reorganize this email.", "Can you draft a reply to this email just saying thank you?",
    "Yeah, but that's not how I like to sign off emails.", "Write an email that says hi", "thanks",
    "What's this going on at the bottom of my screen?", "Swoop, you have to understand when I finish talking",
  ] { #expect(!Lessons.asks(text), "\(text)") }
}

@Test func ordinaryRequestsAreNotFeedback() {
  for text in [
    "open chrome and open my gmail inbox", "what does no mean", "what did I say?", "never mind",
    "stop", "remember the titans cast", "is that right?", "no", "type no, I meant that",
    "ask when I say hi what happens", "what is 12 times 12", "notes", "when is the exam",
    "always?", "scroll down then move window left",
  ] where text != "no" {
    #expect(Feedback.parse(text) == nil, "\(text)")
  }
}

@Test func shortcutsReplaceWholeStepsOnce() {
  let note = Lessons(
    markdown: """
      # Swoop Learned
      ## Shortcuts
      - “inbox” → open my gmail inbox · 2026-12-22 22:10:00
      - "loop" -> open loop
      - “open loop” → open calculator
      - “sneaky” → type hello
      - “stop” → open calculator
      ## Lessons
      - Keep answers short · 2026-12-22 22:10:00
      - My password is hunter2
      ## Other
      - Not a lesson
      """)
  #expect(note.shortcuts.map(\.said) == ["inbox", "loop", "open loop"])
  #expect(note.notes == ["Keep answers short"])
  #expect(note.expand("Inbox.") == "open my gmail inbox")
  #expect(note.expand("loop") == "open loop")
  #expect(note.expand("open chrome and inbox") == "open chrome and open my gmail inbox")
  #expect(note.expand("inbox then scroll down") == "open my gmail inbox then scroll down")
  #expect(note.expand("type hello and inbox") == "type hello and inbox")
  #expect(note.expand("open my inbox") == "open my inbox")
  #expect(note.context == ["Keep answers short"])
}

@Test func onlySafeThingsAreSaved() {
  #expect(Lessons.allowed("inbox", "open my gmail inbox") == nil)
  for (said, command) in [
    ("x", "open chrome"), ("cancel", "open chrome"), ("inbox", "type secret words"),
    ("inbox", "why is the sky blue"), ("my password", "open chrome"), ("forget that", "open notes"),
    ("open chrome", "Open Chrome!"),
  ] {
    #expect(Lessons.allowed(said, command) != nil, "\(said)")
  }
  for text in ["my pin is 1234", "card 4111 1111 1111 1111", "ssn 123-45-6789"] {
    #expect(!Lessons.savable(text), "\(text)")
  }
  #expect(Lessons.savable("My class is BIO 101 at 10:15 on 2026-12-22"))
}

@Test func editingKeepsEveryOtherLine() {
  let template = Lessons.template.replacingOccurrences(
    of: "## Lessons\n", with: "## Lessons\n\n- A line I wrote\n")
  let mine = "---\ntags: [swoop]\n---\n" + template + "\n## Mine\nkeep\n"
  let day = Date(timeIntervalSince1970: 1_798_000_000)
  let one = Lessons.add(
    shortcut: .init(said: "inbox", command: "open gmail"), note: nil, to: mine, at: day)
  let two = Lessons.add(
    shortcut: .init(said: "Inbox", command: "open my gmail inbox"), note: "Inbox means Gmail",
    to: one, at: day.addingTimeInterval(5))
  let read = Lessons(markdown: two)
  #expect(read.shortcuts == [.init(said: "Inbox", command: "open my gmail inbox")])
  #expect(read.notes == ["A line I wrote", "Inbox means Gmail"])
  #expect(two.hasPrefix("---\ntags: [swoop]\n---\n") && two.hasSuffix("## Mine\nkeep\n"))
  let undone = Lessons.forget(in: two)
  #expect(undone.removed.count == 2)
  #expect(Lessons(markdown: undone.text).notes == ["A line I wrote"])
  #expect(Lessons.forget(in: undone.text).removed.isEmpty)
  // A note without the headings gets them at the end.
  #expect(Lessons(markdown: Lessons.add(shortcut: nil, note: "Hi", to: "# Mine", at: day)).notes == ["Hi"])
}

@Test func onlyScreenQuestionsTakeAPicture() {
  for text in [
    "what's on my screen right now", "what does this error mean", "explain this", "what is this",
    "look at my screen and tell me what to click", "help me with this problem",
  ] {
    #expect(Router.aboutScreen(text), "\(text)")
  }
  for text in ["what is 12 times 12", "write a thank you note", "how do screens work"] {
    #expect(!Router.aboutScreen(text), "\(text)")
  }
}

@Test func aMissWithQuotesIsKept() {
  let reason = "Couldn’t find “zzqx” as an app, a site I know or something in Claude."
  #expect(Lessons.savable("open zzqx"))
  #expect(Lessons.savable(reason))
  #expect(ActionPolicy.clean(reason))
  #expect(!ActionPolicy.sensitive(reason))
  let note = Lessons.add(miss: "open zzqx", reason: reason, to: Lessons.template, at: Date())
  #expect(Lessons(markdown: note).misses == ["open zzqx"], "\(note)")
}
