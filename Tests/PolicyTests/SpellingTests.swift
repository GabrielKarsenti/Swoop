import Foundation
import Policy
import Testing

@Test func wordsAreTaughtBySayingThem() {
  func parse(_ text: String) -> Spelling? { Spelling.parse(text, known: ["Swoop"]) }
  let taught: [(String, Spelling)] = [
    ("My last name is spelled K-O-R-S-E-N-D-I.", Spelling("Korsendi")),
    ("It is K-O-R-S-E-N-D-I.", Spelling("Korsendi")),
    ("Corcendi is spelled K O R S E N D I.", Spelling("Korsendi", wrong: "Corcendi")),
    ("My last name is Corcendi, K O R S E N D I.", Spelling("Korsendi", wrong: "Corcendi")),
    ("Swoop, my last name is spelled K, O, R, S, E, N, D, I.", Spelling("Korsendi")),
    ("Slew is spelled S W double O P", Spelling("Swoop", wrong: "Slew")),
    ("No, it's Korsendi, not Corcendi.", Spelling("Korsendi", wrong: "Corcendi")),
    ("I said Swoop, not slew.", Spelling("Swoop", wrong: "slew")),
    ("When I say slew, I mean Swoop.", Spelling("Swoop", wrong: "slew")),
    ("When you hear piatrosky, write Piotroski.", Spelling("Piotroski", wrong: "piatrosky")),
    ("Add Piotroski to my words.", Spelling("Piotroski")),
    ("Add the word yfinance to my dictionary", Spelling("Yfinance")),
    ("Remember the name Korsendi", Spelling("Korsendi")),
  ]
  for (said, meant) in taught { #expect(parse(said) == meant, "\(said) gave \(String(describing: parse(said)))") }
  for said in [
    "When I say browser, open Google Chrome.", "No, I meant open Gmail.", "I meant Slack, not Discord.", "It's cold, not warm.",
    "Is it spelled K A R?", "Remember to call Sam.", "Add milk to my list.", "Play A B C by the Jackson Five", "Open the U S A page",
    "What is the word for that?", "When I say inbox, I mean open my Gmail inbox.", "Remember that I like short answers.",
  ] { #expect(parse(said) == nil, "\(said) gave \(String(describing: parse(said)))") }
}

@Test func aMisheardEntryBecomesTheRightOne() {
  let day = Date(timeIntervalSince1970: 1_798_000_000)
  let note = "# Words\n\n- **Swoop** · also: swoup, swoope\n- **Korcendi** · also: corcendi · seen 2026-12-23\n"
  let next = Vault.respell(Spelling("Korsendi", wrong: "Corcendi"), in: note, at: day)
  #expect(next?.contains("**Korsendi** · also: ") == true)
  #expect(next?.contains("**Korcendi**") == false && next?.contains("**Swoop** · also: swoup, swoope") == true)
  let vault = Vault(files: [("Words.md", next ?? "")])
  #expect(vault.fix("my name is Korcendi") == "my name is Korsendi" && vault.fix("my name is corcendi") == "my name is Korsendi")
  // Saying it again changes nothing.
  #expect(Vault.respell(Spelling("Korsendi", wrong: "Corcendi"), in: next ?? "", at: day) == nil)
  let more = Vault.respell(Spelling("Swoop", wrong: "slew"), in: note, at: day)
  #expect(more?.contains("**Swoop** · also: slew, swoup, swoope") == true)
  #expect(Vault.respell(Spelling("Piotroski"), in: note, at: day)?.contains("- **Piotroski** · seen ") == true)
  #expect(Vault.respell(Spelling("SWOOP"), in: note, at: day)?.contains("- **SWOOP** · also: swoup") == true)
  #expect(Vault.unlearn("korcendi", in: note) == "# Words\n\n- **Swoop** · also: swoup, swoope\n")
  #expect(Vault.unlearn("nobody", in: note) == nil)
}

@Test func swoopOpensItsOwnApp() {
  let vault = Vault(files: [])
  let asks: [(String, Insight)] = [
    ("Open Swoop", .hub(.home)), ("open the Swoop app", .hub(.home)), ("Swoop, open your app", .hub(.home)), ("open yourself", .hub(.home)),
    ("Open your settings", .hub(.settings)), ("open Swoop settings", .hub(.settings)), ("Swoop settings", .hub(.settings)),
    ("can you open Swoop's settings please", .hub(.settings)), ("open the settings for Swoop", .hub(.settings)),
    ("show me my dictation history", .hub(.history)), ("open your history", .hub(.history)), ("show my stats", .hub(.home)),
    ("show me the Swoop analytics", .hub(.home)), ("open my words", .hub(.words)), ("show your shortcuts", .hub(.shortcuts)),
    ("open the Swoop dictionary", .hub(.words)),
  ]
  for (said, page) in asks { #expect(Insight.parse(said, in: vault, front: nil) == page, "\(said) gave \(String(describing: Insight.parse(said, in: vault, front: nil)))") }
  for said in ["open settings", "open system settings", "open Chrome settings", "show my history", "open the Swoop folder", "open history class notes"] {
    if case .hub = Insight.parse(said, in: vault, front: nil) { Issue.record("\(said) opened Swoop") }
  }
}
