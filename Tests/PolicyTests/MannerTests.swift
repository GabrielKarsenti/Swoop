import Foundation
import Testing

@testable import Policy

private let ordinary: Set<String> = [
  "the", "meeting", "with", "is", "on", "monday", "send", "it", "to", "and", "please", "tell", "that", "we", "moved", "claw",
  "paper", "trail", "rose", "bring", "notes", "maria", "report", "ready", "mark", "ask", "about", "folder", "red", "blue", "open",
  "call", "at", "noon", "i", "saw", "today", "for", "dinner", "great", "thanks", "grey", "gray",
]
private func isWord(_ text: String) -> Bool { ordinary.contains(text.lowercased()) }

private let note = """
  # Dictation

  ## Phrases

  - **insert my sign off** · Best,\\nSam
  - **my site** · https://example.com
  - **my site for work** · https://work.example.com
  - **no text** ·

  ## Styles

  - **Messages** · very casual
  - **Chats** · casual
  - **Mail** · formal
  - **Instagram** · Very casual
  """

@Test func phrasesStandForLongerText() {
  let manner = Manner(note)
  #expect(manner.phrases.count == 3)
  #expect(manner.expand("Insert my sign-off.") == "Best,\nSam")
  #expect(manner.expand("Insert my sign off.") == "Best,\nSam")
  #expect(manner.expand("Look at my site, then call me.") == "Look at https://example.com, then call me.")
  // The longest phrase wins, and what it put in isn't searched again.
  #expect(manner.expand("It’s on My Site for Work.") == "It’s on https://work.example.com.")
  #expect(manner.expand("Tommy sites are nice.") == "Tommy sites are nice.")
  #expect(Manner("").expand("Same.") == "Same.")
}

@Test func eachAppHasItsStyle() {
  let manner = Manner(note)
  #expect(manner.style(bundle: "com.apple.MobileSMS", name: "Messages") == .lowercase)
  #expect(manner.style(bundle: "com.hnc.Discord", name: "Discord") == .casual)
  #expect(manner.style(bundle: "com.apple.mail", name: "Mail") == .formal)
  #expect(manner.style(bundle: "com.apple.Notes", name: "Notes") == .formal)
  #expect(manner.style(bundle: "com.google.Chrome", name: "Google Chrome", title: "Inbox · Instagram", web: true) == .lowercase)
  #expect(manner.style(bundle: "com.google.Chrome", name: "Google Chrome", title: "Slack | general", web: true) == .casual)
  // Nothing set: chats get the usual short style, the rest stays as it is.
  #expect(Manner().style(bundle: "com.apple.MobileSMS", name: "Messages") == nil)
  #expect(Manner().style(bundle: "com.apple.mail", name: "Mail") == .formal)
}

@Test func stylesChangeOnlyCapitalsAndTheLastPeriod() {
  let text = "I sent the NASA report to Dana. See you at 6."
  #expect(Manner.dress(text, .formal) == text)
  #expect(Manner.dress(text, .casual) == "I sent the NASA report to Dana. See you at 6")
  #expect(Manner.dress(text, .lowercase, names: ["Dana"]) == "i sent the NASA report to Dana. see you at 6")
  #expect(Manner.dress("Is it ready?", .casual) == "Is it ready?")
  #expect(Manner.dress("On my way.", nil) == "On my way")
  #expect(Manner.dress("One. Two. Three.", nil) == "One. Two. Three.")
  #expect(Manner.dress("Wait...", .casual) == "Wait...")
}

@Test func spokenListsBecomeLists() {
  #expect(
    Polish.lists("Bring these, bullet point water, bullet point snacks, and bullet point a hat.")
      == "Bring these:\n- water,\n- snacks,\n- a hat.")
  #expect(Polish.lists("Number one, call Dana. Number two, book the van.") == "1. call Dana.\n2. book the van.")
  #expect(Polish.lists("1. Apples 2. Bananas") == "1. Apples\n2. Bananas")
  #expect(Polish.lists("One, open it. Two, read it. Three, close it.") == "1. open it.\n2. read it.\n3. close it.")
  for plain in [
    "She was number one and number two was Bob.", "One, I like it. Two, it’s cheap.", "That bullet point is wrong and long.",
    "One day two people met three dogs.", "The number one reason is price.",
  ] { #expect(Polish.lists(plain) == plain) }
  #expect(Polish.bullet("- water,").mark == "- ")
  #expect(Polish.bullet("12. water").text == "water")
  #expect(Polish.bullet("2027 was fine.").mark == "")
  #expect(Polish.item("Water,") == "Water")
  #expect(Polish.item("Open it. Then read it.") == "Open it. Then read it.")
}

@Test func pressEnterOnlyCountsAtTheEnd() {
  #expect(Polish.enter("Sounds good. Press enter.") == ("Sounds good.", true))
  #expect(Polish.enter("Hit return") == ("", true))
  #expect(Polish.enter("That sounds good to me, press enter.") == ("That sounds good to me.", true))
  for text in ["Type your name and press enter.", "Press enter to go on.", "Don’t press enter.", "Then, press enter.",
    "When you’re done, press enter.", "Type your name, press enter.", "Looks good. To save it, press enter."] {
    #expect(Polish.enter(text) == (text, false))
  }
}

@Test func namesFollowTheScreen() {
  let names = Polish.names(in: ["Meeting with Karolyn Vostrikov on Monday", "karolyn: thanks", "Karolyn’s notes"], isWord: isWord)
  #expect(names == ["Karolyn", "Vostrikov"])
  func near(_ text: String) -> String { Polish.nearby(text, names: names, isWord: isWord) }
  #expect(near("Send it to Carolyn.") == "Send it to Karolyn.")
  #expect(near("Carolin’s report is ready.") == "Karolyn’s report is ready.")
  #expect(near("Ask Vostrikoff, please.") == "Ask Vostrikov, please.")
  // Other names and ordinary words stay.
  #expect(near("Ask Maria about the red folder.") == "Ask Maria about the red folder.")
  #expect(near("Karolyn saw it.") == "Karolyn saw it.")
  // Two that fit equally well means nobody knows.
  #expect(Polish.nearby("Call Katherin.", names: ["Catherin", "Katherine"], isWord: isWord) == "Call Katherin.")
}

@Test func fixingANameTeachesIt() {
  func fix(_ typed: String, _ now: String) -> String? {
    Polish.fixed(typed, in: now, isWord: isWord).map { $0.wrong + ">" + $0.right }
  }
  #expect(fix("Send it to Carolyn today.", "Send it to Karolyn today.") == "Carolyn>Karolyn")
  #expect(fix("Open paper trail please.", "Hello. Open PaperTrail please. Bye") == "paper trail>PaperTrail")
  #expect(fix("Carolyn moved the meeting.", "Karolyn moved the meeting.") == "Carolyn>Karolyn")
  #expect(fix("Bring notes to Vostrikoff.", "Bring notes to Vostrikov.") == "Vostrikoff>Vostrikov")
  // Untouched, another choice of words, another person, or a different text.
  #expect(fix("Send it to Carolyn today.", "Send it to Carolyn today. Thanks") == nil)
  #expect(fix("Bring the red folder.", "Bring the blue folder.") == nil)
  #expect(fix("Send it to Carolyn today.", "Send it to Vostrikov today.") == nil)
  #expect(fix("Send it to Carolyn today.", "") == nil)
  #expect(fix("Send it to Carolyn today.", "Something else is here now.") == nil)
  // Half typed.
  #expect(fix("Send it to Carolyn today.", "Send it to K today.") == nil)
}

@Test func learnedNamesGoInTheWordsNote() {
  let day = Date(timeIntervalSince1970: 1_800_000_000)
  let words = "# Words\n\n- **Claude** · also: clod, clot\n- **Fernbase**\n"
  #expect(Vault.teach("Claude", wrong: "Clawd", in: words, at: day)?.contains("- **Claude** · also: clawd, clod, clot\n") == true)
  #expect(Vault.teach("Claude", wrong: "clod", in: words, at: day) == nil)
  #expect(Vault.teach("Fernbase", wrong: "Fern bays", in: words, at: day)?.contains("- **Fernbase** · also: fern bays") == true)
  let new = Vault.teach("Karolyn", wrong: "Carolyn", in: words, at: day)!
  #expect(new.contains("- **Karolyn** · also: carolyn · seen 2027-01-15\n"))
  let vault = Vault(files: [("Words.md", new)])
  #expect(vault.corrections.contains { $0.wrong == "carolyn" && $0.right == "Karolyn" })
  #expect(vault.names.contains("Karolyn"))
}

@Test func editsAreTakenFromPlainWords() {
  for text in ["Make this shorter.", "Um, can you make it more formal?", "Turn this into bullets", "Translate this to Spanish.", "Rewrite this", "Fix this."] {
    #expect(Edit.isOne(text), "\(text)")
  }
  // With text selected, these are still something to type.
  for text in ["Make sure this works before Friday.", "Fix the lamp in the hall.", "Sounds good, thanks.", "Send it to Dana.", "Change of plans, we meet at 6."] {
    #expect(!Edit.isOne(text), "\(text)")
  }
  for text in ["Shorter", "Change the name from Sam to Priya", "In Spanish", "All caps", "More polite please"] {
    #expect(Edit.isOne(text, meant: true), "\(text)")
  }
  for text in ["Open Chrome", "What’s the weather?", "Search for flights to Boston"] { #expect(!Edit.isOne(text, meant: true), "\(text)") }
}

@Test func onlyTheEditedTextComesBack() {
  let text = "Let’s meet at 3."
  #expect(Edit.accept("Sure, here’s the shorter version:\n\nMeet at 3.", for: text) == "Meet at 3.")
  #expect(Edit.accept("“Meet at 3.”", for: text) == "Meet at 3.")
  #expect(Edit.accept("1. One  \n2. Two", for: text) == "1. One\n2. Two")
  #expect(Edit.accept("I’m sorry, I can’t help with that.", for: text) == nil)
  #expect(Edit.accept("", for: text) == nil)
  #expect(Edit.accept(nil, for: text) == nil)
  #expect(Edit.accept(String(repeating: "long ", count: 400), for: text) == nil)
  #expect(Edit.frame("Meet at 3.", like: "Let’s meet at 3. ") == "Meet at 3. ")
}

@Test func otherLanguagesKeepTheirWords() {
  #expect(Polish.isEnglish("Can you send me the report by Thursday please"))
  #expect(Polish.isEnglish("Ok"))
  #expect(!Polish.isEnglish("Eu preciso de um carro novo para ir trabalhar amanhã"))
  #expect(!Polish.isEnglish("¿Me puedes mandar el informe antes del jueves por favor?"))
}

@Test func controlTurnsDictationIntoARequest() {
  var key = TalkKeys()
  #expect(key.press(down: true, control: true, at: 0) == .command)
  #expect(key.press(down: false, at: 2) == .finish)
  #expect(key.press(down: true, at: 5) == .start)
  #expect(key.control(down: true, at: 5.1) == .command)
  #expect(key.press(down: false, at: 7) == .finish)
  #expect(key.control(down: true, at: 8) == .none)
  #expect(key.press(down: true, others: true, control: true, at: 9) == .none)
}

@Test func sendThisPromptSends() {
  let body = "Try to keep it as simple as you can."
  for end in [
    "Send us prompt. And now send a prompt.", "Send this prompt.", "Send the prompt now.", "Okay, send this prompt.", "Now send it.", "Send it.",
    "Send prompt", "Sent this prompt.", "And now send this prompt.", "Hit send.", "Press enter.",
  ] {
    #expect(Polish.enter(body + " " + end) == (body, true), "\(end)")
    #expect(Ear.confirms("send this prompt") == .send)
  }
  #expect(Polish.enter("Try to keep it as simple as you can, send this prompt.") == (body, true))
  #expect(Polish.enter("Try to keep it as simple as you can and send this prompt.") == (body, true))
  #expect(Polish.enter("Send this prompt.") == ("", true))
  // Here the words are part of the message.
  for text in [
    "Write an email to Sam about lunch. Send it.", "Open the app. Then send a prompt.", "Tell me how to send a prompt.", "I will send it.",
    "When you are done, send the prompt.", "Paste the text and send the prompt.", "Did you send it?", "Draft a reply to Maya. Send the message.",
    "I never got the prompt.", "Make a button that says send this prompt.",
  ] { #expect(Polish.enter(text) == (text, false), "\(text)") }
}
