import CoreGraphics
import Foundation
import Testing

@testable import Policy

@Test func gmailInChromeIsAnAppThenASite() throws {
  let steps = try Router.route("open chrome and open my gmail inbox")
  #expect(steps == [.action(.open("com.google.Chrome")), .app("my gmail inbox")])
  #expect(Sites.find("my gmail inbox")?.url.absoluteString == "https://mail.google.com/mail/#inbox")
}

@Test func siteNamesIgnoreFillerAndCanNameABrowser() {
  for phrase in ["gmail", "my Gmail", "the gmail website", "Google Mail"] {
    #expect(Sites.find(phrase)?.url.host == "mail.google.com")
  }
  #expect(Sites.find("my gmail inbox in chrome")?.browser == "com.google.Chrome")
  #expect(Sites.find("youtube on safari")?.browser == "com.apple.Safari")
  #expect(Sites.find("gmail")?.browser == nil)
  for phrase in ["outlook in my google chrome", "my outlook inbox on the chrome browser", "outlook using chrome"] {
    #expect(Sites.find(phrase)?.browser == "com.google.Chrome", "\(phrase)")
    #expect(Sites.find(phrase)?.url.host == "outlook.office.com", "\(phrase)")
  }
  for phrase in ["", "my", "chorme", "starred", "gmail password", "in chrome"] {
    #expect(Sites.find(phrase) == nil)
  }
}

@Test func everySiteIsAllowedByPolicy() throws {
  for name in [
    "gmail", "gmail inbox", "google calendar", "google drive", "google docs", "google sheets",
    "google slides", "google maps", "google photos", "google", "youtube", "github", "linkedin",
    "reddit", "wikipedia", "netflix", "amazon",
  ] {
    let url = try #require(Sites.find(name)?.url)
    #expect(ActionPolicy.safeWebsite(url))
  }
  #expect(
    try Router.route("go to youtube") == [.action(.browse(URL(string: "https://www.youtube.com/")!))]
  )
}

@Test func commandsForTheFrontAppAreNotQuestions() throws {
  for text in ["compose a new email", "play", "toggle dark mode", "archive this"] {
    #expect(try Router.route(text) == [.within(text)])
  }
  for text in ["how do I compose an email?", "what is a star", "play or pause?"] {
    #expect(try Router.route(text) == [.question(text)])
  }
  #expect(
    try Router.route("open gmail and compose a new email") == [
      .app("gmail"), .within("compose a new email"),
    ])
}

@Test func onlyRelatedControlsCanStandIn() {
  #expect(Rules.related("compose a new email", "Compose"))
  #expect(Rules.related("starred", "Starred"))
  #expect(Rules.related("my inbox", "Inbox 12 unread"))
  for label in ["New tab", "Open app", "The page", "Settings", ""] {
    #expect(!Rules.related("open the new chorme page", label))
  }
  // Related controls still pass the same press policy.
  for label in ["Send email", "Delete email", "Buy now", "Sign in"] {
    #expect(!ActionPolicy.allowedPress(Control(1, "AXButton", label)))
  }
}

@Test func fullScreenPiecesJoinOnlyWithinTheirOwnWindow() {
  func window(_ id: UInt32, _ y: CGFloat, _ height: CGFloat, pid: Int32 = 7, layer: Int = 0)
    -> WindowCandidate
  {
    WindowCandidate(
      id: id, pid: pid, frame: CGRect(x: 0, y: y, width: 1728, height: height), layer: layer)
  }
  let frame = CGRect(x: 0, y: 33, width: 1728, height: 1084)
  let browser = [window(1, 33, 41), window(2, 74, 81), window(3, 155, 962)]
  let extra = [window(4, 0, 33), window(5, 33, 1084, pid: 8), window(6, 400, 50, layer: 103)]
  #expect(
    WindowCandidate.pieces(browser + extra, pid: 7, focused: frame).map(\.id) == [1, 2, 3])
  // Missing content, another app or a window still sliding in is not enough.
  #expect(WindowCandidate.pieces([browser[0], browser[1]] + extra, pid: 7, focused: frame).isEmpty)
  #expect(
    WindowCandidate.pieces(browser, pid: 7, focused: frame.offsetBy(dx: 300, dy: 0)).isEmpty)
}

@Test func namingASiteAndABrowserIsEnough() throws {
  #expect(try Router.route("outlook in my google chrome") == [.app("outlook in my google chrome")])
  #expect(try Router.route("open outlook in chrome") == [.app("outlook in chrome")])
  // Talk that only mentions a site stays a question.
  for text in ["youtube", "is gmail better in chrome", "what is outlook"] {
    guard case .question = try Router.route(text)[0] else {
      Issue.record("\(text)")
      continue
    }
  }
}

private func app(_ bundle: String, _ name: String) -> AppChoice {
  AppChoice(bundle: bundle, name: name, url: URL(fileURLWithPath: "/Applications/\(name).app"))
}

@Test func claudeChatGPTAndCodexAreApps() throws {
  for (said, name) in [
    "open Claude": "Claude", "Go to Claude": "Claude", "go to claude.": "Claude", "open cloud": "Claude", "go back to the Claude desktop app": "Claude",
    "Open Claude desktop": "Claude", "open up claude": "Claude", "open my claude app for me": "Claude", "open claude on my desktop": "Claude",
    "show me claude": "Claude", "go to chat gpt": "ChatGPT", "Open ChatGPT, please": "ChatGPT", "launch the chatgpt app": "ChatGPT",
    "open Codex": "Codex", "go to codex": "Codex", "open code x": "Codex", "switch to the codex app": "Codex",
  ] {
    guard case .app(let place)? = try Router.route(said, spoken: true).first else { Issue.record("\(said)"); continue }
    #expect(Sites.assistant(place) == name, "\(said)")
  }
  #expect(try Router.route("go to Claude and scroll down") == [.app("Claude"), .action(.scroll(-1))])
  // What they say about the website is still the website.
  #expect(try Router.route("visit claude") == [.action(.browse(URL(string: "https://claude.ai/")!))])
  #expect(try Router.route("go to claude.ai") == [.action(.browse(URL(string: "https://claude.ai")!))])
  for page in ["claude website", "the claude website in chrome", "claude in chrome", "chatgpt online", "claude usage", "propeller chat in claude"] {
    #expect(Sites.assistant(page) == nil, "\(page)")
  }
}

@Test func theInstalledAppWinsUnlessTheyWantTheWebsite() {
  let claude = app("com.anthropic.claudefordesktop", "Claude"), gpt = app("com.openai.codex", "ChatGPT"), atlas = app("com.openai.atlas", "ChatGPT Atlas")
  let apps = [claude, gpt, atlas]
  for name in ["Claude", "claude desktop", "my claude app on the desktop"] { #expect(AppChoice.asked(name, in: apps) == [claude], "\(name)") }
  for name in ["ChatGPT", "chat gpt app", "Codex", "the codex app"] { #expect(AppChoice.asked(name, in: apps) == [gpt], "\(name)") }
  let codex = app("com.example.codex", "Codex")
  #expect(AppChoice.asked("codex", in: apps + [codex]) == [codex])
  for name in ["the claude website", "chatgpt online", "claude in chrome"] {
    #expect(AppChoice.asked(name, in: apps).isEmpty && Sites.find(name) != nil, "\(name)")
  }
}
