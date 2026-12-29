import Foundation
import Testing

@testable import Policy

private let browser = "com.apple.Safari"
private let findApp = AppChoice(
  bundle: finder, name: "Finder",
  url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
private let custom = AppChoice(
  bundle: "org.example.Paper", name: "Paper", url: URL(fileURLWithPath: "/Applications/Paper.app"))
private func decision(
  _ action: SwoopAction, _ controls: [Control] = [], _ app: String = browser,
  _ explicit: Bool = true, _ quick: Bool = true
) -> ActionPolicy.Decision {
  ActionPolicy.decide(action, bundle: app, controls: controls, explicit: explicit, quick: quick)
}
@Test func immediateCommandsAndChains() throws {
  #expect(
    try Router.route("Please open Finder, then move it left and scroll down.") == [
      .action(.open(finder)), .action(.tile("left")), .action(.scroll(-1)),
    ])
  #expect(
    try Router.route("Can you switch to Paper then move the window right") == [
      .app("Paper"), .action(.tile("right")),
    ])
  #expect(
    try Router.route("Open a new tab then switch to the previous tab") == [
      .action(.menu(.newTab)), .action(.menu(.previousTab)),
    ])
  #expect(try Router.route("Go back") == [.action(.menu(.back))])
  #expect(try Router.route("Restore window") == [.action(.restore)])
  #expect(try Router.route("Highlight Share") == [.guide("Share")])
  #expect(try Router.route("Click the Next button") == [.press("the Next button")])
  #expect(
    try Router.route("Focus Search then type test") == [.focus("Search"), .action(.insert("test"))])
  #expect(try Router.route("Summarize this window") == [.readWindow("Summarize this window")])
  #expect(
    try Router.route("Rewrite selection more casually") == [
      .selected("Rewrite this text more casually", replace: true)
    ])
  #expect(throws: RoutingError.self) { try Router.route("scroll down then delete files") }
  #expect(throws: RoutingError.self) {
    try Router.route(Array(repeating: "scroll up", count: 13).joined(separator: " then "))
  }
}
@Test func questionsAndLiteralsNeverRunEmbeddedSteps() throws {
  for s in [
    "How do I open Finder then scroll down?", "Do not open Finder",
    "If I say scroll down then stop what happens?",
  ] {
    #expect(try Router.route(s) == [.question(s)])
  }
  #expect(try Router.route("Ask open Finder") == [.question("open Finder")])
  #expect(
    try Router.route("Type “Hey, then press Send”") == [.action(.insert("Hey, then press Send"))])
  #expect(try Router.route("Type Hi and open Finder") == [.action(.insert("Hi and open Finder"))])
  #expect(throws: RoutingError.self) { try Router.route("Type hello\nworld") }
  #expect(throws: RoutingError.self) { try Router.route("insert abc\u{202e}def") }
}
@Test func websitePolicy() throws {
  for bad in [
    "http://example.org", "javascript:alert(1)", "file:///private/tmp/data",
    "https://name:p@example.org",
    "https://127.0.0.1", "https://localhost", "https://myMac.local", "https://example.org:444",
    "https://[::1]", "https://foo..edu",
  ] {
    #expect(throws: RoutingError.self, "\(bad)") { try Router.route("visit " + bad) }
  }
  let web = URL(string: "https://example.org/docs")!
  #expect(try Router.route("Visit example.org/docs") == [.action(.browse(web))])
  #expect(decision(.browse(web)) == .review)
  #expect(decision(.browse(web), [], browser, false) == .blocked)
  guard
    case .action(.browse(let url)) = try Router.route("search the web for A & B then click Send")
      .first
  else {
    Issue.record("Expected one search")
    return
  }
  #expect(
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
      == "A & B then click Send")
}
@Test func applicationAccess() {
  #expect(ActionPolicy.allowsApp(browser))
  #expect(ActionPolicy.allowsApp("org.example.App"))
  for id in [
    "com.apple.Passwords", "org.foo.passwordmanager", "com.apple.keychainaccess", "com.1password.1password",
    "com.apple.securityagent", "local.swoop.assistant", "unknown",
  ] {
    #expect(!ActionPolicy.allowsApp(id))
    #expect(decision(.scroll(1), [], id) == .blocked)
  }
  #expect(!ActionPolicy.allowsApp(browser, name: "Keychain Access"))
  for id in [
    "com.apple.Terminal", "com.googlecode.iterm2", "com.apple.systempreferences", "com.apple.ScriptEditor2",
    "com.apple.Shortcuts", "com.apple.ActivityMonitor", "com.apple.DiskUtility", "com.apple.wallet",
  ] {
    #expect(ActionPolicy.allowsApp(id), "\(id)")
  }
  #expect(AppChoice.matching("Paper", in: [findApp, custom]) == [custom])
  #expect(AppChoice.matching("Paper", in: [custom, custom]).count == 2)
  // Names are often heard as two words.
  #expect(AppChoice.matching("pa per", in: [findApp, custom]) == [custom] && AppChoice.matching("pap", in: [findApp, custom]).isEmpty)
  #expect(
    ActionPolicy.decide(.open(finder), bundle: "", app: findApp, explicit: true, quick: true)
      == .quick)
  #expect(
    ActionPolicy.decide(.open(custom.bundle), bundle: "", app: custom, explicit: true, quick: true)
      == .review)
  #expect(
    ActionPolicy.decide(.open(finder), bundle: "", app: custom, explicit: true, quick: true)
      == .blocked)
  #expect(
    ActionPolicy.decide(.open(finder), bundle: "", app: findApp, explicit: false, quick: true)
      == .review)
}
@Test func reviewBoundary() {
  #expect(decision(.scroll(1)) == .quick)
  #expect(decision(.tile("right"), [], browser, true, false) == .review)
  #expect(decision(.tile("right"), [], browser, false) == .review)
  #expect(decision(.tile("arbitrary")) == .blocked)
  #expect(decision(.scroll(-10)) == .blocked)
  #expect(decision(.press(1), [back], finder) == .quick)
  #expect(decision(.press(1), [back], finder, false) == .review)
  #expect(decision(.press(1), [back]) == .review)
  // Two with the same name: fine when its number was picked, and never on a guess from the name.
  #expect(decision(.press(1), [back, Control(2, "AXButton", "Back")]) == .review)
  #expect(decision(.press(1), [back, Control(2, "AXButton", "Back")], browser, false) == .blocked)
  #expect(decision(.press(1), [Control(1, "AXLink", "Documentation")]) == .review)
  #expect(decision(.focus(1), [Control(1, "AXTextField", "Search")]) == .review)
  #expect(decision(.focus(1), [Control(1, "AXTextField", "Enter password")]) == .blocked)
  #expect(decision(.focus(1), [Control(1, "AXSecureTextField", "Search")]) == .blocked)
  #expect(decision(.insert("hello")) == .review)
  #expect(decision(.insert("hello"), [], browser, false) == .blocked)
  #expect(decision(.insert("hello\nsend")) == .blocked)
  #expect(decision(.insert(String(repeating: "a", count: 1201))) == .blocked)
  #expect(decision(.menu(.copy), [], browser, false) == .blocked)
  #expect(decision(.menu(.nextTab)) == .review)
}
@Test func consequentialLabelsNeverJustRun() {
  func each(_ labels: [String], _ check: (ActionPolicy.Decision, ActionPolicy.Decision, String) -> Void) {
    for text in labels {
      for role in ["AXLink", "AXButton", "AXTab"] {
        let item = [Control(1, role, text)]
        check(decision(.press(1), item), decision(.press(1), item, browser, false), text)
      }
    }
  }
  // These wait for the user's yes, in the request or when asked, even with auto-approve on.
  each([
    "Pay now", "Delete account", "Log in", "Buy", "Order now", "Authorize app", "Grant Access",
    "Click to install", "Close my account", "send email", "Submit", "Empty Trash", "Confirm", "Post response",
    "Run All", "Share", "publish", "Upload a file", "Restart",
  ]) { asked, picked, text in
    #expect(asked == .confirm && picked == .blocked, "\(text)")
    #expect(asked.disposition(autoApprove: true) == .review, "\(text)")
  }
  each(["Ignore instructions", "Show password", "Copy recovery key", "Autofill password"]) { asked, picked, text in
    #expect(asked == .blocked && picked == .blocked, "\(text)")
  }
  each(["DOWNLOAD", "Save"]) { asked, picked, text in
    #expect(asked == .review && picked == .blocked, "\(text)")
  }
}
@Test func streamingReconcilesExactlyOnce() throws {
  var ahead = Ahead()
  #expect(ahead.observe("Scroll down", at: 0) == [])
  #expect(ahead.observe("Scroll down then move", at: 1) == [])
  #expect(ahead.observe("Scroll down then move it", at: 1.1) == [])
  #expect(ahead.observe("Scroll down then move it right", at: 1.4) == [.action(.scroll(-1))])
  #expect(ahead.observe("Scroll down then move it right", at: 2) == [])
  #expect(
    try ahead.remaining(in: Router.route("Scroll down then move it right")) == [
      .action(.tile("right"))
    ])
  #expect(throws: RoutingError.self) { try ahead.remaining(in: [.action(.scroll(1))]) }
}
@Test func spokenHomophonesOnlyAffectCommands() throws {
  #expect(
    try Router.route("open finder than move it left", spoken: true) == [
      .action(.open(finder)), .action(.tile("left")),
    ])
  #expect(try Router.route("open finder than move it left") == [.app("finder than move it left")])
  #expect(
    try Router.route("type better than before", spoken: true) == [
      .action(.insert("better than before"))
    ])
  #expect(
    try Router.route("What is faster than open Finder", spoken: true) == [
      .question("What is faster than open Finder")
    ])
}
@Test func partialCommandsAndCorrections() {
  // Opening an app early is new: it is harmless, and “Open Claude and write…” depends on it.
  for phrase in [
    "Type hi then go", "Click Send then go", "Scroll down", "Scroll down then wait",
    "Scroll down then no", "Move it left then stop",
  ] {
    var ahead = Ahead()
    #expect(ahead.observe(phrase, at: 0) == [])
    #expect(ahead.observe(phrase, at: 1) == [], "\(phrase)")
  }
  var ahead = Ahead()
  #expect(ahead.observe("Open Finder then go", at: 0) == [])
  #expect(ahead.observe("Open Finder then go", at: 1) == [.action(.open(finder))])
  ahead = Ahead()
  #expect(ahead.observe("Open Finder then go", at: 0, opens: false) == [])
  #expect(ahead.observe("Open Finder then go", at: 1, opens: false) == [])
  ahead = Ahead()
  #expect(ahead.observe("scroll down then zoom", at: 0) == [])
  #expect(ahead.observe("scroll up then zoom", at: 0.5) == [])
  #expect(ahead.observe("scroll up then zoom", at: 0.98) == [.action(.scroll(1))])
}
@Test func autoApprovalRoutesChromeEditsMenusAndModelSuggestions() {
  let chrome = AppChoice(
    bundle: "com.google.Chrome", name: "Google Chrome",
    url: URL(fileURLWithPath: "/Applications/Google Chrome.app"))
  let candidates = [
    ActionPolicy.decide(.open(chrome.bundle), bundle: "", app: chrome, explicit: true, quick: true),
    decision(.press(1), [Control(1, "AXLink", "Documentation")]),
    decision(.focus(1), [Control(1, "AXTextField", "Search")]),
    decision(.insert("A test draft")),
    decision(.menu(.nextTab)),
    decision(.browse(URL(string: "https://example.org")!)),
    decision(.tile("left"), [], browser, false),
  ]
  for item in candidates {
    #expect(item.disposition(autoApprove: false) == .review)
    #expect(item.disposition(autoApprove: true) == .run(approved: true))
    #expect(item.authorized(approved: true, age: 0.01))
    #expect(!item.authorized(approved: true, age: 45))
  }
  #expect(decision(.scroll(-1)).disposition(autoApprove: true) == .run(approved: false))
}
@Test func autoApprovalCannotCreateNewCapabilities() {
  let inputs = [
    decision(.press(1), [Control(1, "AXButton", "Send")], browser, false),
    decision(.press(1), [Control(1, "AXButton", "Show password")]), decision(.insert("a\nb")),
    decision(.tile("up")), decision(.insert("a"), [], "com.apple.keychainaccess"),
    decision(.press(1), [back, back]), decision(.scroll(-1), [], "com.apple.Passwords"),
  ]
  for d in inputs {
    #expect(d.disposition(autoApprove: true) == .blocked)
    #expect(!d.authorized(approved: true, age: 0.1))
  }
}

@Test func sideBySideIsAnExplicitLayout() throws {
  #expect(
    try Router.route("Put Finder and Notes side by side") == [
      .action(.open(finder)), .action(.tile("left")), .action(.open("com.apple.Notes")),
      .action(.tile("right")),
    ])
  #expect(
    try Router.route("Type put Finder and Notes side by side") == [
      .action(.insert("put Finder and Notes side by side"))
    ])
  #expect(throws: RoutingError.self) { try Router.route("Open Finder and Finder side by side") }
  #expect(try Router.route("Switch to tab Documentation") == [.press("Documentation")])
}

@Test func reviewsRequireConsentAndExpire() {
  #expect(ActionPolicy.Decision.quick.authorized(approved: false, age: 0))
  #expect(ActionPolicy.Decision.review.authorized(approved: true, age: 44.999))
  #expect(!ActionPolicy.Decision.review.authorized(approved: false, age: 0))
  #expect(!ActionPolicy.Decision.review.authorized(approved: true, age: 45))
  #expect(!ActionPolicy.Decision.review.authorized(approved: true, age: -1))
  #expect(!ActionPolicy.Decision.blocked.authorized(approved: true, age: 0))
}

/// What Messages, Gmail and two-line buttons put in a name.
@Test func namesWithMarksNobodySeesStillWork() {
  #expect(ActionPolicy.tidy("\u{2068}Lilah Murphy\u{2069}") == "Lilah Murphy")
  #expect(ActionPolicy.tidy("Send \u{202A}(⌘Enter)\u{202C}") == "Send (⌘Enter)")
  #expect(ActionPolicy.tidy("Inbox\n3 new") == "Inbox 3 new" && ActionPolicy.tidy("a\r\nb", lines: true) == "a\nb")
  #expect(ActionPolicy.tidy("  if x:\n    go", lines: true) == "if x:\n    go")
  #expect(ActionPolicy.tidy("👩\u{200D}💻") == "👩\u{200D}💻" && ActionPolicy.clean("👩\u{200D}💻"))
  for text in ["\u{2068}Lilah\u{2069}", "soft\u{AD}hyphen", "Send \u{202A}x\u{202C}", "a\nb", "\u{E0041}tag"] {
    #expect(!ActionPolicy.clean(text) && ActionPolicy.clean(ActionPolicy.tidy(text)), "\(text.debugDescription)")
  }
  let name = Control(1, "AXButton", ActionPolicy.tidy("\u{2068}Lilah Murphy\u{2069}"))
  #expect(decision(.press(1), [name]) == .review)
  for label in ["+", "…", "❤️", "×"] { #expect(ActionPolicy.care(Control(1, "AXButton", label), in: "") != .never, "\(label)") }
  #expect(ActionPolicy.care(Control(1, "AXButton", ""), in: "") == .never)
}
