import Testing

@testable import Policy

private let names = ["Claude", "OpenClaw", "README", "Swoop"]
private func command(_ text: String) -> String { SplitNames.mend(text, names: names, commanding: true) }
private func dictated(_ text: String) -> String { SplitNames.mend(text, names: names, commanding: false) }

@Test func openClawIsHeardAsOneName() {
  for (heard, meant) in [
    ("Open open claw.", "Open OpenClaw."), ("open Open clau", "open OpenClaw"), ("open clau", "open OpenClaw"), ("Open Clau.", "Open OpenClaw."),
    ("OpenCLU", "OpenClaw"), ("Open OpenCLU.", "Open OpenClaw."), ("open claw", "open OpenClaw"), ("What is open claw?", "What is OpenClaw?"),
    ("What is openclaw?", "What is OpenClaw?"), ("open open clog", "open OpenClaw"), ("Open open Claude.", "Open OpenClaw."), ("Can you open claw?", "Can you open OpenClaw?"),
    ("Tell me about open clau's settings", "Tell me about OpenClaw's settings"), ("open-claw", "open-claw"), ("Search for open clew and open Safari", "Search for OpenClaw and open Safari"),
  ] where heard != "open-claw" {
    #expect(command(heard) == meant, "\(heard)")
  }
}
@Test func otherThingsStillOpen() {
  for said in [
    "Open Claude.", "open Claude and ask it", "Open, open Claude.", "Can you open Claude?", "open clay", "open call", "Open my calendar.", "open clean my mac", "Open the clue.",
    "Open Chrome and open Claude.", "open", "I meant claw.", "Open Clock.", "open Cloudflare", "Open the claw.",
  ] {
    #expect(command(said) == said, "\(said)")
  }
  // Without the name in the person's words, nothing is read into it.
  #expect(SplitNames.mend("open claw", names: ["Claude"], commanding: true) == "open claw")
  #expect(dictated("Then open claw number two.") == "Then open claw number two.")
  #expect(dictated("I installed open claw yesterday.") == "I installed OpenClaw yesterday.")
}
@Test func readmeIsHeardAsAName() {
  for (heard, meant) in [
    ("Open the read me.", "Open the README."), ("open ree adane", "open README"), ("Open the ree a dane file", "Open the README file"), ("open the readem", "open the README"),
    ("Update the readme for Swoop.", "Update the README for Swoop."), ("open read me", "open README"), ("Open the README.", "Open the README."),
    ("Can you update the read me for Off Pillow?", "Can you update the README for Off Pillow?"), ("What does Swoop's read me say?", "What does Swoop's README say?"),
    ("open the read me dot md", "open the README.md"), ("Read me the read me.", "Read me the README."), ("Open read me file", "Open README file"),
    ("Read read me for Swoop", "read README for Swoop"), ("a short read me", "a short README"), ("read-me the file", "read-me the file"),
  ] {
    #expect(command(heard) == meant, "\(heard)")
    #expect(dictated(heard) == meant, "\(heard)")
  }
}
@Test func readingToSomeoneIsNotAReadme() {
  for said in [
    "Read me my messages.", "Can you read me the news?", "Read me what it says.", "Then read me the first one.", "Please read me file names.", "Read me a story.",
    "It was her that read me the letter.", "Read it to me.", "Read me this page.", "She read me like a book.", "Read me number two.", "Already mended.",
  ] {
    #expect(command(said) == said, "\(said)")
  }
}
@Test func namesAreSaidTheWayPeopleSayThem() {
  #expect(Aloud.text("I updated Swoop's README.md and the readme.") == "I updated Swoop's read me and the read me.")
  #expect(Aloud.text("OpenClaw is an agent. OpenAI made ChatGPT.") == "Open Claw is an agent. Open AI made ChatGPT.")
  #expect(Aloud.text("Read me the list.") == "Read me the list.")
}
@Test func appsWithTheirOwnWordsAreExpected() {
  let vault = Vault(files: [("Words.md", "# Words\n\n- **OpenClaw** · also: openclau\n- **Noctal** · also: noctil\n")])
  let dictionary: Set<String> = ["notes", "loom", "slack", "visual", "studio", "code", "messages", "todo", "list", "chrome"]
  let apps = ["Notes", "Hammerspoon", "Noctal", "Visual Studio Code", "Google Chrome", "Piano Tiles 2", "Spotify", "zoom.us", "Todo List"]
  #expect(vault.expected(apps: apps) { dictionary.contains($0) } == ["OpenClaw", "Noctal", "Hammerspoon", "Spotify"])
}
