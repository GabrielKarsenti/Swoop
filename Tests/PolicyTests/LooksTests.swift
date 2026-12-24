import CoreGraphics
import Foundation
import Testing

@testable import Policy

private let messages = "com.apple.MobileSMS"
private let day = Date(timeIntervalSince1970: 1_798_000_000)

@Test func onlyOrdinaryNamesAreKept() {
  for (label, name) in [
    ("Compose", "New message"), ("Search", "Search"), ("Message", "Message box"), ("Start FaceTime", "Start FaceTime"),
  ] { #expect(Look.name(label, in: messages) == name, "\(label)") }
  #expect(Look.name("Inbox 12 unread") == "Inbox")
  #expect(Look.name("Search (⌘K)") == "Search")
  #expect(Look.name("Address and search bar", in: "com.google.Chrome") != nil)
  // People, chats, files, amounts and secrets never are.
  for label in [
    "Maya Chen", "Trip report draft", "Call mom about dinner", "$1,204.18", "Conversation with Sam", "budget.xlsx",
    "Password", "Terminal", "maya@example.com", "", "12:41",
  ] { #expect(Look.name(label, in: messages) == nil, "\(label)") }
}
@Test func onlyPlainButtonsStaySharp() {
  let icon = CGSize(width: 28, height: 28)
  #expect(Look.sharp("New chat", size: icon) && Look.sharp("Search", size: icon))
  #expect(!Look.sharp("Search", size: CGSize(width: 700, height: 40)))
  for label in ["Maya Chen", "Account", "Profile", "Inbox 3", "Your profile photo"] {
    #expect(!Look.sharp(label, size: icon), "\(label)")
  }
}

private let marks = [
  Vault.Mark(tag: "1", name: "New message", also: ["compose"], rect: CGRect(x: 300, y: 18, width: 24, height: 24), area: false),
  Vault.Mark(tag: "2", name: "Message box", rect: CGRect(x: 420, y: 960, width: 800, height: 30), area: false),
  Vault.Mark(tag: "A", name: "Conversations", rect: CGRect(x: 0, y: 60, width: 340, height: 940), area: true),
]
private let start = """
  ---
  app: Messages
  bundle: com.apple.MobileSMS
  ---
  # Messages

  [[About Swoop]]

  ## Where things are

  - **Search** · top left

  ## Shortcuts

  - **New message** · Command N

  """
private let size = CGSize(width: 1335, height: 1003)

@Test func picturesGoInTheAppsNoteAndCanBeRead() {
  let text = Vault.picture("Swoop sees Messages.jpg", window: size, marks: marks, in: start, at: day)
  #expect(text.contains("![[Swoop sees Messages.jpg|760]]"))
  #expect(text.contains("- **Search** · top left") && text.contains("- **New message** · Command N"))
  let vault = Vault(files: [("Apps/Messages.md", text)])
  let look = vault.look(bundle: messages)
  #expect(look?.pins.map(\.name) == ["New message", "Message box"])
  // An unnamed button gets its name from where it is, in windows of other sizes too.
  let window = CGRect(x: 50, y: 40, width: 1335, height: 1003)
  #expect(look?.name(at: CGPoint(x: 50 + 312, y: 40 + 30), in: window) == "New message")
  #expect(look?.name(at: CGPoint(x: 50 + 400, y: 40 + 30), in: window) == nil)
  #expect(look?.name(at: CGPoint(x: 312, y: 30), in: CGRect(x: 0, y: 0, width: 1000, height: 700)) == "New message")
  #expect(look?.pin(for: "compose button")?.name == "New message")
  #expect(look?.pin(for: "conversations") == nil)
  #expect(vault.place(of: "message box", in: messages)?.parts[1] == "bottom right" || vault.place(of: "message box", in: messages)?.parts[1] == "bottom center")
}
@Test func claudeGetsPlacesWithoutTheNumbers() {
  let text = Vault.picture("Swoop sees Messages.jpg", window: size, marks: marks, in: start, at: day)
  let brief = Vault(files: [("Apps/Messages.md", text)]).brief(for: "start a new message", app: "Messages")
  #expect(brief.contains("What it looks like] New message · top left"), "\(brief)")
  #expect(!brief.contains("1335") && !brief.contains("![["))
}
@Test func aNewPictureReplacesTheOldOneButKeepsHandWrittenLines() {
  var text = Vault.picture("Swoop sees Messages.jpg", window: size, marks: marks, in: start, at: day)
  // The user renames one and removes “seen”.
  text = text.components(separatedBy: "\n").map {
    $0.contains("spot 312, 30") ? "- **Start a text** · top left · spot 312, 30 of 1335 × 1003" : $0
  }.joined(separator: "\n")
  let again = Vault.picture("Swoop sees Messages.jpg", window: size, marks: marks, in: text, at: day.addingTimeInterval(90_000))
  #expect(again.components(separatedBy: "![[").count == 2)
  #expect(again.components(separatedBy: "## What it looks like").count == 2)
  let pins = Vault(files: [("Apps/Messages.md", again)]).look(bundle: messages)?.pins.map(\.name)
  #expect(pins == ["Start a text", "Message box"])
  #expect(again.contains("## Shortcuts") && again.contains("## Where things are"))
  // Learned from a click: only a line is added.
  let clicked = Vault.picture(
    nil, window: size,
    marks: [.init(tag: "", name: "Emoji", rect: CGRect(x: 1290, y: 965, width: 20, height: 20), area: false)], in: again, at: day)
  #expect(clicked.contains("![[Swoop sees Messages.jpg") && clicked.contains("**Emoji**"))
  #expect(Vault(files: [("Apps/Messages.md", clicked)]).look(bundle: messages)?.pins.count == 3)
}
@Test func sitesHaveNamesAndTheirOwnNotes() {
  #expect(Sites.title(URL(string: "https://mail.google.com/mail/u/0/#inbox")!) == "Gmail")
  #expect(Sites.title(URL(string: "https://www.google.com/")!) == "Google")
  #expect(Sites.title(URL(string: "https://github.com/someone/thing")!) == "GitHub")
  #expect(Sites.title(URL(string: "https://mybank.example.com/")!) == nil)
  let note = Vault.picture(
    "Swoop sees Gmail.jpg", window: size, marks: marks, in: "---\nsite: Gmail\n---\n# Gmail\n", at: day)
  #expect(Vault(files: [("Sites/Gmail.md", note)]).look(site: "Gmail")?.pins.count == 2)
}
@Test func askingAboutPictures() {
  let text = Vault.picture("Swoop sees Messages.jpg", window: size, marks: marks, in: start, at: day)
  let vault = Vault(files: [("Apps/Messages.md", text)])
  func ask(_ said: String) -> Insight? { Insight.parse(said, in: vault, front: nil) }
  for said in ["learn this screen", "learn what this looks like", "remember what this page looks like", "Learn this app"] {
    #expect(ask(said) == .study(app: nil), "\(said)")
  }
  #expect(ask("learn what Messages looks like") == .study(app: "messages"))
  #expect(ask("show me what Messages looks like") == .picture(app: "Messages"))
  #expect(ask("show me your pictures") == .picture(app: nil))
  for said in ["learn that", "learn it", "what does a heat pump look like", "show me what a heat pump looks like", "remember this", "learn this", "save this page", "study this page", "show me the picture of the lake"] {
    #expect(ask(said) == nil, "\(said)")
  }
  for said in ["learn this screen", "remember what this page looks like", "learn what Messages looks like"] {
    #expect(Feedback.parse(said) == nil, "\(said)")
  }
}
