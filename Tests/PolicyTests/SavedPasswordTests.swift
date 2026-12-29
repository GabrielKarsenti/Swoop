import Foundation
import Policy
import Testing

private let github = SavedPassword(name: "GitHub", place: .site("github.com"))
private let work = SavedPassword(name: "Work", place: .site("github.com"))
private let google = SavedPassword(name: "Main account", place: .site("accounts.google.com"))
private let reader = SavedPassword(name: "Library", place: .app(bundle: "org.library.reader", name: "Library Reader", signature: "anchor apple"))
private func box(_ pages: String..., bundle: String = "com.google.Chrome", app: String = "Google Chrome") -> SavedPassword.Box {
  .init(bundle: bundle, app: app, pages: pages.map { URL(string: $0)! })
}
private func words(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }

@Test func anAddressIsKeptAsTheExactSite() {
  for (typed, site) in [
    ("github.com", "github.com"), ("https://www.GitHub.com/login?next=/a", "github.com"), (" accounts.google.com ", "accounts.google.com"),
    ("https://example.com:8443/x", "example.com:8443"), ("https://example.com:443", "example.com"), ("github.com.", "github.com"),
    ("localhost:3000", "localhost:3000"), ("http://localhost:3000/login", "localhost:3000"), ("www.com", "www.com"),
  ] {
    #expect(SavedPassword.site(typed) == site, "\(typed)")
  }
  for typed in [
    "", "github", "http://github.com", "https://github.com@evil.example", "https://me:pw@github.com", "file:///etc/passwd", "javascript:alert(1)",
    "git hub.com", "https://", "ftp://github.com",
  ] {
    #expect(SavedPassword.site(typed) == nil, "\(typed)")
  }
}

@Test func aSitePasswordOnlyFitsItsOwnEncryptedPage() {
  for page in ["https://github.com/login", "https://www.github.com/session", "https://GITHUB.com:443/"] { #expect(github.fits(box(page)), "\(page)") }
  for page in [
    "http://github.com/login", "https://github.com.evil.example/login", "https://evil.example/github.com", "https://github.com@evil.example/",
    "https://gist.github.com/", "https://github.co/", "https://notgithub.com/", "https://github.com:8443/", "about:blank", "data:text/html,github.com",
    "file:///github.com", "https://xn--gthub-n4a.com/", "https://gіthub.com/",
  ] {
    guard URL(string: page) != nil else { continue }
    #expect(!github.fits(box(page)), "\(page)")
  }
  // Somebody else's page around it or inside it.
  #expect(!github.fits(box("https://github.com/login", "https://evil.example/")) && !github.fits(box("https://evil.example/", "https://github.com/")))
  #expect(github.fits(box("https://github.com/frame", "https://github.com/login")))
  #expect(!github.fits(box()) && !github.fits(box("https://github.com/", bundle: "org.evil.browser", app: "Browser")))
  #expect(github.fits(box("https://github.com/", bundle: "com.apple.Safari")) && !SavedPassword.isBrowser("com.google.chromeevil"))
}

@Test func anAppPasswordOnlyFitsItsApp() {
  #expect(reader.fits(box(bundle: "org.library.reader")) && reader.fits(box("file:///Applications/x.html", bundle: "org.library.reader")))
  #expect(!reader.fits(box(bundle: "org.library.reader2")) && !reader.fits(box("https://library.org/", bundle: "org.library.reader")))
  #expect(!reader.fits(box("https://library.org/")) && !github.fits(box(bundle: "org.library.reader")))
  let odd = SavedPassword(name: "Odd", place: .app(bundle: "com.google.Chrome", name: "Google Chrome", signature: ""))
  #expect(!odd.fits(box("https://evil.example/")) && !odd.fits(box()))
}

@Test func theRightPasswordIsChosenForTheBox() {
  let all = [github, google, reader], login = box("https://github.com/login"), evil = box("https://github.com.evil.example/")
  #expect(SavedPassword.choose("", from: all, for: login) == .found(github) && SavedPassword.choose("github", from: all, for: login) == .found(github))
  #expect(SavedPassword.choose("google", from: all, for: box("https://accounts.google.com/v3/signin")) == .found(google))
  #expect(SavedPassword.choose("", from: all + [work], for: login) != .found(github) && SavedPassword.choose("work", from: all + [work], for: login) == .found(work))
  #expect(SavedPassword.choose("", from: [], for: login) == .none(SavedPassword.empty))
  for name in ["", "github", "google", "library", "netflix"] {
    guard case .none(let why) = SavedPassword.choose(name, from: all, for: evil) else { Issue.record("\(name) was typed on the wrong site"); continue }
    #expect(why.contains("github.com.evil.example"), "\(why)")
  }
  #expect(github.refusal(box("http://github.com/")).contains("isn’t encrypted"))
  #expect(github.refusal(box("https://evil.example/", "https://github.com/")).contains("evil.example inside github.com"))
  // Where no saved password belongs, nobody is told to add one.
  let nowhere = [
    (box("http://github.com/"), "isn’t encrypted"), (box("data:text/html,x", "https://github.com/"), "can’t tell which website"),
    (box("https://evil.example/", "https://github.com/"), "evil.example inside github.com"), (box(), "isn’t on a website"),
    (box("https://github.com/", bundle: "org.library.reader", app: "Reader"), "inside Reader"),
  ]
  for (place, why) in nowhere {
    for name in ["", "github"] {
      guard case .none(let said) = SavedPassword.choose(name, from: all, for: place) else { Issue.record("typed: \(why)"); continue }
      #expect(said.contains(why) && !said.contains("Add it"), "\(said)")
    }
  }
}

@Test func whatIsEnteredIsChecked() {
  #expect(SavedPassword.problem(name: "GitHub", password: "tulip 42!") == nil && SavedPassword.problem(name: "GitHub", password: " pässwörd ") == nil)
  for (name, password) in [("", "a"), ("  ", "a"), ("…", "a"), (String(repeating: "a", count: 61), "a"), ("GitHub", ""), ("GitHub", "a\nb"), ("GitHub", String(repeating: "a", count: 5000))] {
    #expect(SavedPassword.problem(name: name, password: password) != nil, "\(name.prefix(9)) \(password.prefix(9))")
  }
  #expect(github.label == "GitHub password" && SavedPassword(name: "Bank password", place: .site("bank.com")).label == "Bank password")
}

@Test func askingForASavedPasswordIsUnderstood() throws {
  for (said, name, rest) in [
    ("Type my password.", "", ""), ("type my GitHub password", "github", ""), ("Swoop, please enter my saved password here", "", ""),
    ("fill in my password for GitHub", "github", ""), ("type my password in the password box", "", ""), ("use my saved Google password", "google", ""),
    ("Type my GitHub password and press Sign in", "github", "press Sign in"), ("put in my password, then press enter", "", "press enter"),
  ] {
    let wish = SavedPassword.wish(said)
    #expect(wish?.name == name && wish?.rest == rest, "\(said) gave \(String(describing: wish))")
  }
  for said in [
    "type my password is tulip42", "type password", "type my new password", "type tulip42", "what is my GitHub password", "type my username and password",
    "change my password", "click the password box", "type my passwords", "send my password to Maya",
  ] {
    #expect(SavedPassword.wish(said) == nil, "\(said)")
  }
}

@Test func aSavedPasswordIsAStepOfItsOwn() throws {
  #expect(try Router.route("type my password") == [.password("")] && Router.route("enter my GitHub password") == [.password("github")])
  let steps = try Router.route("open github.com and type my password")
  #expect(steps.count == 2 && steps.last == .password(""), "\(steps)")
  let pressed = try Router.route("type my GitHub password and press Sign in")
  #expect(pressed.first == .password("github") && pressed.count == 2, "\(pressed)")
  #expect(try Router.route("type my dog is called Max") != [.password("")])
  // A shortcut can't stand for it.
  #expect(!Lessons.runnable("type my password"))
}

@Test func theBrainOnlyNamesASavedPassword() {
  #expect(Move.parse("password 4") == .password(4, "") && Move.parse("password 4 GitHub") == .password(4, "GitHub") && Move.parse("password here") == .password(nil, ""))
  #expect(SavedPassword.note([]) == "" && SavedPassword.note([github]) == " · saved password")
  #expect(SavedPassword.note([github, work]) == " · saved passwords: GitHub, Work (say which)")
  for access in [Access.passwordBoxes, .full] {
    let rules = Thinking.rules(access)
    #expect(rules.contains("password N ") && rules.contains("“saved password”") && !rules.contains("KEPT") && rules.count < 14_400, "\(rules.count)")
  }
  for access in [Access(), .freely, Access.full.subtracting(.passwordBoxes)] {
    let rules = Thinking.rules(access)
    #expect(!rules.contains("password N ") && !rules.contains("saved password") && !rules.contains("KEPT"))
  }
}

@Test func dictationWaitsUntilItIsClear() {
  func match(_ text: String, ended: Bool) -> Dictation.Match { Dictation.match(words(text), ended: ended) }
  for text in ["type my", "type my github", "type my github password", "type the saved"] { #expect(match(text, ended: false) == .waiting, "\(text)") }
  for text in ["type my password", "type my github password"] { #expect(match(text, ended: true) == .none, "\(text)") }
  #expect(match("type my password and press sign in", ended: false) == .none)
  for text in ["type my dog is called Max today", "type my password is tulip", "type hello there"] {
    guard case .found = match(text, ended: true) else { Issue.record("\(text) is text to type"); continue }
  }
  guard case .found = match("type my dog is", ended: false) else { Issue.record("It still waits"); return }
}

@Test func onACallTheSavedOneIsUsedWhenNamed() {
  #expect(SpokenPassword.mayOpen("type my password") && !SpokenPassword.mayOpen("type my saved password"))
}

@Test func commandsDoNotReachTheSavedPasswords() {
  for command in [
    "security find-generic-password -s 'Swoop saved password' -w", "security find-generic-password -s \"swoop saved\"\" password\" -g",
    "security dump-keychain -d", "/usr/bin/security dump-key\\chain",
  ] {
    #expect(SavedPassword.isReached(by: command), "\(command)")
  }
  #expect(!SavedPassword.isReached(by: "ls ~/Desktop") && !SavedPassword.isReached(by: "security find-identity -v"))
}
