import Foundation
import Testing

@testable import Policy

private let apps: Set<String> = ["claude", "google chrome", "chrome", "messages", "music"]
private func known(_ name: String) -> Bool { apps.contains(Rules.normal(name)) || Sites.find(name) != nil }
private let board = URL(string: "https://boards.example.com/team")!

@Test func oneSuccessBecomesAShortcut() throws {
  let made = try #require(
    Lessons.practice(
      "pull up my team board", [.go(board), .press("Backlog")], front: "Google Chrome", known: known))
  #expect(made.command == "go to https://boards.example.com/team then click Backlog")
  #expect(try Router.route(made.command) == [.action(.browse(board)), .press("Backlog")])

  let note = Lessons.add(practiced: made, to: Lessons.template, at: Date(timeIntervalSince1970: 0))
  let lessons = Lessons(markdown: note)
  #expect(lessons.practiced == [made])
  #expect(lessons.shortcuts.isEmpty)
  for text in ["team board", "open the team board in chrome", "Can you show me my team board, please", "go to my team board"] {
    let hit = try #require(lessons.similar(text), "\(text)")
    #expect(hit.practiced && hit.shortcut == made)
  }
  #expect(lessons.similar("close my team board") == nil)
  #expect(lessons.similar("team board settings") == nil)
  #expect(Lessons(markdown: Lessons.drop("open the team board", from: note)).practiced.isEmpty)
  #expect(Lessons.forget(in: note).removed.count == 1)
}

@Test func aButtonIsLearnedWithItsApp() {
  let made = Lessons.practice("start a new chat in claude", [.press("New session")], front: "Claude", known: known)
  #expect(made?.command == "open Claude then click New session")
  #expect(Lessons.core("start a new chat in claude") == Lessons.core("open up a new chat in Claude please"))
  #expect(Lessons.core("start a timer") != Lessons.core("stop a timer"))
  let new = Key("cmd+n")!
  let keyed = Lessons.practice("new chat in claude", [.open("Claude"), .key(new)], front: "Finder", known: known)
  #expect(keyed?.command == "open Claude then press ⌘N")
  #expect(try! Router.route("open Claude then press ⌘N").last == .key(new))
  #expect(Lessons.practice("close the chat in claude", [.open("Claude"), .key(Key("cmd+w")!)], front: nil, known: known) == nil)
  // A site counts too, when the user named it.
  let mail = URL(string: "https://mail.google.com/mail/u/0/#inbox")
  #expect(
    Lessons.practice("starred mail in gmail", [.press("Starred")], front: "Google Chrome", page: mail, known: known)?
      .command == "go to https://mail.google.com/mail/ then click Starred")
  #expect(Lessons.practice("starred mail", [.press("Starred")], front: "Google Chrome", page: mail, known: known) == nil)
  // These act on whatever is open, which may be another mail next time.
  for label in ["Archive", "Mute", "Mark as read", "Reply"] {
    #expect(
      Lessons.practice(label + " maya in gmail", [.press(label)], front: "Google Chrome", page: mail, known: known) == nil)
  }
  // Without the app's name it could mean something else in another app.
  #expect(Lessons.practice("start a new chat", [.press("New session")], front: "Claude", known: known) == nil)
}

@Test func onlySafeLastingStepsAreLearned() {
  func learns(_ said: String, _ did: [Lessons.Did]) -> Bool {
    Lessons.practice(said, did, front: "Google Chrome", known: known) != nil
  }
  #expect(learns("show the team board", [.go(board)]))
  // Words that point at something new each time.
  for said in [
    "open the latest team board", "open this board", "team board for tomorrow", "open board 7", "is the board up?",
    "send the board", "stop", "write on the board",
  ] {
    #expect(!learns(said, [.go(board)]), "\(said)")
  }
  // Already instant.
  #expect(!learns("open messages", [.open("Messages")]))
  #expect(!learns("youtube", [.go(URL(string: "https://www.youtube.com/")!)]))
  // Steps that send, delete, pay, sign in, or hold something private.
  for label in ["Send", "Delete", "Buy now", "Sign in", "Order 5531", "Lunch plans for the whole team on Friday"] {
    #expect(!learns("show the team board", [.go(board), .press(label)]), "\(label)")
  }
  for page in ["https://example.com/a?session=abc", "https://example.com/u/1234567", "https://www.google.com/search?q=a"] {
    #expect(!learns("show the team board", [.go(URL(string: page)!)]), "\(page)")
  }
  #expect(!learns("show the team board", [.go(board), .other]))
  #expect(!learns("show the team board", []))
  #expect(!learns("show the team board", [.open("Nowhere")]))
}

@Test func unhappyWordsAreRecognized() {
  for text in ["no", "Wrong.", "that’s not right", "no, not that one", "that didn’t work"] {
    #expect(Feedback.unhappy(text), "\(text)")
  }
  for text in ["that worked", "good job", "open notes", "november plans"] {
    #expect(!Feedback.unhappy(text), "\(text)")
  }
}

@Test func spokenShortcutsArePressed() throws {
  #expect(try Router.route("press command n") == [.key(Key("cmd+n")!)])
  #expect(try Router.route("press Command Shift T") == [.key(Key("cmd+shift+t")!)])
  #expect(try Router.route("hit control tab") == [.key(Key("ctrl+tab")!)])
  for text in ["press N", "press Compose", "press the command button", "press shift supervisor"] {
    guard case .press = try Router.route(text)[0] else {
      Issue.record("\(text)")
      continue
    }
  }
}
