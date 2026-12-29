import Testing

@testable import Policy

@Test func sayingSendIsApproval() {
  for said in [
    "open Claude and write a prompt that says make the button blue and send it",
    "write a prompt in claude that says make the button blue, then send it",
    "Reply to Maya that I’m on my way and send it.",
    "send Maya a message saying dinner is at seven",
    "send it", "ok send it now", "yes, go ahead and send it", "can you send it?", "click send", "hit enter",
    "text mom I’m running late", "text mom saying don’t send the kids yet",
    "email maya@example.com that the draft is ready", "shoot Maya a quick text saying hi",
    "write maya an email about friday and when you’re done send it", "send the draft to Maya",
    "message Sam I’ll be there at five",
  ] {
    #expect(Consent.read(said).verdict == .send, "\(said)")
  }
}
@Test func draftMeansWait() {
  for said in [
    "draft a reply to Maya", "read the email from Maya and draft a reply", "write Maya an email but don’t send it",
    "write a message to Sam saying I’m late but don’t send it yet", "write it as a draft",
    "make a draft of an email to Maya", "write Maya a text and let me see it first",
    "write a prompt that says make it blue, but let me check it first", "reply to Maya and wait for me",
    "write the email, I’ll send it myself", "write her back but show me before you send it",
    "write the reply and send it when I say so", "write it up without sending it",
    "can you draft an email to my manager asking for a day off", "if she says yes send it",
  ] {
    #expect(Consent.read(said).verdict == .hold, "\(said)")
  }
}
@Test func anythingElseAsks() {
  for said in [
    "reply to Maya", "write Maya an email about Friday", "should I send it", "open the one Maya will send",
    "how do I send a message in Slack", "draft a reply and send it", "open the text box", "open my drafts",
    "find the email from Sam", "open messages",
  ] {
    #expect(Consent.read(said).verdict == .ask, "\(said)")
  }
}
/// A prompt goes to the AI right away. Only “draft” and the ways to say “wait” keep it.
@Test func promptsGoByThemselves() {
  for said in [
    "write a prompt that says add a form that people can send to me",
    "write a prompt that says send an email when the build fails",
    "write a prompt that says make the button blue", "write a prompt", "Write a prompt in my current Claude",
    "Open Claude and write a prompt about the login page", "in claude write a prompt that says hello",
    "can you write me a quick prompt to fix the footer", "write um a prompt to Claude that says that the page is slow",
    "write a /goal prompt for Claude to finish the app", "write another prompt in a new chat to add a dark mode",
    "write a prompt to draft an email to my professor", "write a prompt in claude to draft an email to my professor",
    "write a prompt to ask me before it deletes anything important in the folder",
    "write a prompt that makes it wait for me on every screen of the setup", "make a prompt for codex to clean up the tests",
    "prompt it to add a footer", "prompt Claude to add a footer", "tell Claude to add a footer", "ask ChatGPT for three dinner ideas",
    "write a message to Claude saying the build works", "type a prompt that says fix the notes app",
    "so like can you tell it the sleep page keeps showing yesterday's night", "well could you ask claude why the build is slow",
    "um can you write a prompt for claude code to like fix the thing", "tell it to keep going but skip the tests for now",
    "have chat gpt compare the macbook air and the pro", "get claude to fix the login page",
    "open a new claude chat and get it to review my physics lab report", "switch to claude and tell it to run the tests",
    "ask claude to show me the plan first", "ask chatgpt to let me review it before it finishes", "tell claude to wait for me before it pushes", "tell claude to stop",
    "in chat gpt ask for a lasagna recipe", "send a prompt to the noctal chat to fix the alarm", "reply to claude saying yes go ahead",
    "write a prompt about my notes app", "draft a prompt to fix the footer\nok now write a prompt to fix the header",
  ] {
    #expect(Consent.read(said).verdict == .send, "\(said)")
    #expect(Consent.sendsPrompt(said), "\(said)")
    #expect(Reminder.line(for: said).contains("They want it sent"), "\(said)")
  }
  for said in [
    "draft a prompt that says make the button blue", "draft a prompt to fix the footer", "Open Claude and draft a prompt about dogs",
    "write a draft prompt about dogs", "write a prompt to fix the footer but don't send it yet",
    "write a prompt to fix the footer and let me see it first", "write a prompt that says fix the footer, just a draft",
    "write a prompt that says fix the footer. Leave it in the box.", "write a prompt to fix the footer, draft it first",
    "write a prompt for claude to fix the login and send it tomorrow", "tell claude to fix the footer but don't send it",
    "write a prompt about dogs\nactually don't send it", "um draft a prompt about dogs", "write a prompt about dogs, draft",
    "um can you write a prompt to fix the footer but don't send it",
    "so like can you tell claude to fix the footer but don't send it",
  ] {
    #expect(Consent.read(said).verdict == .hold, "\(said)")
    #expect(!Consent.sendsPrompt(said), "\(said)")
    #expect(!Reminder.line(for: said).contains("They want it sent"), "\(said)")
  }
  // Nothing to send, or nobody asked for a prompt.
  for said in [
    "write a prompt in my notes about dogs", "write a prompt in obsidian that says fix the footer", "open the prompt box",
    "write me a prompt I can paste later", "write a note about the prompt", "how do I write a prompt", "make this prompt shorter",
    "click the prompt field", "what prompt should I write", "open Claude", "write a prompt and copy it", "reply to the prompt",
    "write into the prompt box hello", "get claude open", "have claude ready", "tell it to me", "what did I tell claude yesterday",
    "so like can you tell it to me", "like the post about claude", "don't tell claude yet", "ask me how it went", "write an email about the prompt",
  ] {
    #expect(!Consent.sendsPrompt(said), "\(said)")
    #expect(Consent.read(said).verdict != .send, "\(said)")
  }
  #expect(Consent.read("send the prompt to Claude tomorrow").verdict == .hold)
  #expect(!Consent.waits("ask claude to show me the plan first") && !Consent.holds("ask claude to show me the plan first"))
  #expect(Consent.holds("tell claude to fix the footer but don't send it") && Consent.holds("um draft a prompt about dogs"))
  #expect(Consent.read("write a prompt about dogs").covers(nil) && Consent.read("write a prompt about dogs").covers("Send"))
  #expect(!Consent.read("write a prompt about dogs").covers("Post"))
}
@Test func laterWordsWinAndOnlyCoverTheirOwnButton() {
  #expect(Consent.read("draft a reply to Maya\nok send it").verdict == .send)
  #expect(Consent.read("text mom I’m late\nactually don’t send it").verdict == .hold)
  // A change about something else leaves the first answer standing.
  #expect(Consent.read("draft a reply to Maya\nmake it shorter").verdict == .hold)
  let send = Consent.read("write it and send it")
  #expect(send.covers(nil) && send.covers("Send") && send.covers("Send message"))
  #expect(!send.covers("Post") && !send.covers("Submit") && !send.covers("Share") && !send.covers("Delete"))
  #expect(Consent.read("write a comment and post it").covers("Post"))
  #expect(Consent.read("text mom I’m late and text dad I’m late").verbs.count == 2)
  #expect(!Consent.read("draft it").covers(nil))
}

/// When it isn’t clear, waiting is the right way to be wrong.
@Test func manyWaysToSaySendOrWait() {
  let cases: [(String, Consent.Verdict)] = [
    ("reply to maya and tell her I'm on my way and send it", .send),
    ("send maya a message saying I'm on my way", .send),
    ("message maya that I'm running late", .send),
    ("text my mom I'll be home at six", .send),
    ("shoot ben a text saying lunch at noon", .send),
    ("tell maya on messages that I'm outside", .ask),
    ("go ahead and send an email to the travel office asking when room choice opens", .send),
    ("write an email to the travel office asking when room choice opens", .ask),
    ("email the travel office asking when room choice opens then send it", .send),
    ("write it out and send it off", .send),
    ("write up a reply and just send it", .send),
    ("draft an email to the travel office", .hold),
    ("draft up a text to maya", .hold),
    ("make a draft of a reply to maya", .hold),
    ("write a rough draft reply to maya", .hold),
    ("write maya back but don't send it yet", .hold),
    ("write maya back but do not send it", .hold),
    ("reply to maya but let me read it before it goes out", .hold),
    ("reply to maya and leave it for me to send", .hold),
    ("reply to maya but hold off on sending", .hold),
    ("write a message to maya and wait for me to approve it", .hold),
    ("write a message to maya and show me before sending", .hold),
    ("text maya that I'll send it tomorrow", .send),
    ("text maya don't send it yet", .hold),
    ("reply to maya saying the draft looks great", .ask),
    ("reply to maya saying the draft looks great and send it", .send),
    ("reply to maya saying please send it by friday", .ask),
    // The draft is what Claude is asked for.
    ("tell claude to write a draft of my essay", .send),
    ("open the drafts folder in gmail", .ask),
    ("open my sent mail", .ask),
    ("did my last email send", .ask),
    ("what did maya send me", .ask),
    ("find the file ben sent me", .ask),
    ("open gmail", .ask),
    ("send it", .send),
    ("ok send it", .send),
    ("submit it", .send),
    ("post it", .send),
    ("write a post about my project and post it", .send),
    ("write a prompt that says fix the login bug and hit send", .send),
    ("write a prompt that says fix the login bug and press enter", .send),
    ("write a prompt in claude asking for three names, send that", .send),
    ("never mind don't send", .hold),
  ]
  for (said, want) in cases {
    let got = Consent.read(said).verdict
    if got != want { Issue.record("\(said) → \(got), wanted \(want)") }
  }
}

/// The ways people really ask, which used to wait or stop.
@Test func askingToSendIsEnough() {
  for said in [
    "open messages and send a text to Lilah Murphy hi", "text her hi", "I want to send a text to Maya saying hi",
    "I need to send an email to my professor asking for an extension", "I'd like to text mom I'm on my way",
    "send a text to mom see you tomorrow", "text mom see you tomorrow", "send mom a text", "message Sam happy birthday",
    "text Maya asking if she's free tomorrow", "I want to email Leo the notes",
  ] { #expect(Consent.read(said).verdict == .send, "\(said)") }
  for said in [
    "I want to send it myself", "I'll send it", "I want to see it first", "I want to read it before it goes out",
    "send a text to Maya tomorrow", "send the email I wrote tomorrow", "write to Maya, I need to check it first",
  ] { #expect(Consent.read(said).verdict == .hold, "\(said)") }
}

/// Conditions, later times and second thoughts. True means it goes out after the countdown.
@Test func trickySending() {
  let cases: [(Bool, String)] = [
    (false,"reply to Maya and send it tomorrow"),(false,"write it and send it when I'm back"),
    (false,"send it if she's online"),(false,"send it later"),(false,"text Maya tomorrow"),
    (false,"send it, wait"),(false,"send it, actually no"),(false,"send it\nhold on"),(false,"send it\nonly if she agrees"),
    (false,"send that in ten minutes"),(false,"reply to Leo and send it, never mind"),
    (false,"if she says yes, send it"),(false,"send it once he replies"),(false,"send it unless it's too long"),
    (false,"text Maya that I'm late, wait"),
    (true,"text Maya I'll be there tomorrow"),(true,"text Maya that I'll come if it doesn't rain"),
    (true,"ask Maya if she's free and send it"),(true,"reply to Maya saying see you tomorrow and send it"),
    (true,"tell Leo that when he gets home he should call me and send it"),(true,"once you're done, send it"),
    (true,"write it up and when it's ready send it"),(true,"let's send it"),(true,"wait, send it"),
    (true,"email Leo that the later one is better and send it"),(true,"send it"),(true,"send it now"),
    (true,"reply saying no and send it"),(true,"text mom I'm on my way"),(true,"send Maya the link"),
  ]
  for (yes, said) in cases { #expect(Consent.read(said).covers("Send") == yes, "\(said)") }
}
