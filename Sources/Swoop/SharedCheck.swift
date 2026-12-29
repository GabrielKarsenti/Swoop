import AppKit
import Policy
import WebKit

/// `Swoop --check-shared FOLDER LINK…` reads posts the way the app does, but everything stays in that
/// folder: the links arrive there, and so do the list and the notes. `--held` acts as if the person
/// needed Swoop for a while in the middle of a note, and `--slow` plays videos at their own speed. What
/// was read from each post stays next to the list, and `--rewrite` makes the notes from it again. `--report`
/// shows what Claude and ChatGPT would hear about all of it. `--sign-in` plays the person who signs in for a post that
/// needs it, with a cookie that is never sent, so the site shows no more than before.
@MainActor
enum SharedCheck {
  private struct Read: Codable {
    let link: PostLink
    let text: PostText
  }
  static func run(_ arguments: [String]) async throws {
    guard let path = arguments.first else { throw Problem("Say in which folder.") }
    let folder = URL(fileURLWithPath: path, isDirectory: true), drop = folder.appendingPathComponent("drop", isDirectory: true)
    let preferences = UserDefaults(suiteName: "local.swoop.assistant.trial")!
    preferences.removeObject(forKey: "sharedFolder")
    preferences.removeObject(forKey: "neverShared")
    preferences.removeObject(forKey: "siteAccounts")
    let inbox = Inbox(folder.appendingPathComponent("shared.json"), drop: drop, keep: folder.appendingPathComponent("Original Files", isDirectory: true), preferences: preferences) { folder.appendingPathComponent("memory", isDirectory: true) }
    inbox.blocked = { AppDelegate.locked ? "Waits until your Mac is unlocked." : CGDisplayIsAsleep(CGMainDisplayID()) != 0 ? "Waits until your Mac’s screen is on." : nil }
    if arguments.contains("--slow") { PostPage.speed = 1 }
    var held: Double?
    if arguments.contains("--held") { inbox.isBusy = { held.map { ProcessInfo.processInfo.systemUptime - $0 < 6 } ?? false } }
    try FileManager.default.createDirectory(at: drop, withIntermediateDirectories: true)
    for (n, link) in arguments.dropFirst().filter({ !$0.hasPrefix("--") }).enumerated() {
      try Data((link + "\n").utf8).write(to: drop.appendingPathComponent("\(n).txt"))
    }
    let start = ProcessInfo.processInfo.systemUptime
    var last = "", idle = 0, signs = arguments.contains("--sign-in")
    func say(_ text: String) {
      print(String(format: "%6.1f  ", ProcessInfo.processInfo.systemUptime - start) + text)
      fflush(stdout)
    }
    if arguments.contains("--rewrite") {
      inbox.rest = 0
      for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.lastPathComponent.hasPrefix("read-") && file.pathExtension == "json" {
        let read = try JSONDecoder().decode(Read.self, from: Data(contentsOf: file))
        inbox.add(read.link, read: read.text)
      }
    }
    inbox.start()
    while idle < 12 {
      let now = inbox.stage.map { stage in (inbox.list[stage.id]?.link.key ?? "") + ": " + stage.text } ?? inbox.waits
      if now != last, !now.isEmpty { say(now) }
      if let id = inbox.stage?.id, let post = inbox.list[id], let text = post.text {
        let file = folder.appendingPathComponent("read-" + post.link.key.replacingOccurrences(of: "/", with: "-"))
        try? Data(text.prompt(post.link).utf8).write(to: file.appendingPathExtension("txt"))
        try? JSONEncoder().encode(Read(link: post.link, text: text)).write(to: file.appendingPathExtension("json"))
      }
      if now.hasSuffix("Writing the note"), held == nil, arguments.contains("--held") {
        try await Task.sleep(for: .seconds(2))
        held = ProcessInfo.processInfo.systemUptime
        say("the person needs Swoop")
      }
      if let held, ProcessInfo.processInfo.systemUptime - held > 6 { inbox.check() }
      last = now
      // Waiting for a second try takes minutes, so that counts as the end too.
      idle = inbox.stage == nil && (inbox.list.next(at: Date()) == nil || !inbox.waits.isEmpty && held == nil) ? idle + 1 : 0
      if idle > 4, signs, let place = inbox.list.posts.first(where: { $0.trouble == .signIn })?.link.place {
        (signs, idle) = (false, 0)
        say("signs in to " + place.title)
        inbox.signIn(place)
        try await Task.sleep(for: .seconds(4))
        await SiteSignIn.store(place).httpCookieStore.setCookie(cookie(for: place))
        try await Task.sleep(for: .seconds(5))
        say("the window is \(window(place) == nil ? "gone" : "STILL THERE"), signed in to \(inbox.accounts.map(\.title).joined(separator: " and "))")
      }
      if ProcessInfo.processInfo.systemUptime - start > 1500 { throw Problem("Not done after 25 minutes.") }
      try await Task.sleep(for: .milliseconds(250))
    }
    for post in inbox.list.posts.reversed() {
      say("\(post.state.rawValue): \(post.link.url.absoluteString) \(post.why) \(post.note ?? "")")
    }
    if arguments.contains("--sign-in") { say("at the end signed in to: \(inbox.accounts.map(\.title).joined(separator: " and "))") }
    if arguments.contains("--report") { print("\nWhat Claude and ChatGPT get:\n" + inbox.report("") + "\n") }
    inbox.stop()
    print("left in the drop folder:", (try? FileManager.default.contentsOfDirectory(atPath: drop.path)) ?? [])
  }

  // MARK: Finding a note again

  /// `Swoop --check-notes NEW-FOLDER` writes notes with the same title, moves and changes them like a person would, and
  /// looks whether each post still finds its own. Nothing is opened and no model runs.
  static func notes(_ arguments: [String]) async throws {
    guard let path = arguments.first else { throw Problem("Say in which folder.") }
    let folder = URL(fileURLWithPath: path, isDirectory: true), vault = folder.appendingPathComponent("Vault", isDirectory: true), saved = vault.appendingPathComponent("Saved from Phone", isDirectory: true)
    let manager = FileManager.default
    try manager.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
    try manager.createDirectory(at: vault.appendingPathComponent("Ideas"), withIntermediateDirectories: true)
    let preferences = UserDefaults(suiteName: "local.swoop.assistant.trial")!
    for key in ["sharedFolder", "neverShared", "siteAccounts"] { preferences.removeObject(forKey: key) }
    let inbox = Inbox(folder.appendingPathComponent("shared.json"), drop: nil, keep: folder.appendingPathComponent("Original Files", isDirectory: true), preferences: preferences) { vault.appendingPathComponent("Swoop Memory", isDirectory: true) }
    inbox.rest = 0
    var wrong = 0
    func check(_ words: String, _ isRight: Bool) {
      if !isRight { wrong += 1 }
      print((isRight ? "right  " : "WRONG  ") + words)
      fflush(stdout)
    }
    func settle() async throws { for _ in 0..<200 where inbox.list.next(at: Date()) != nil || inbox.stage != nil { try await Task.sleep(for: .milliseconds(50)) } }
    func text(_ file: URL) -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
    func file(_ name: String) -> URL { saved.appendingPathComponent(name) }
    /// Which note Claude and ChatGPT would be sent to, by what only this post says.
    func note(_ words: String) -> String {
      let lines = inbox.report(words).components(separatedBy: "\n")
      return lines.first { $0.hasPrefix("  Note: ") }.map { String($0.dropFirst(8)).replacingOccurrences(of: vault.path + "/", with: "") } ?? "none"
    }
    // The first sentence makes the title, so all of these are called the same.
    let links = ["https://www.example.org/first", "https://www.example.org/second", "https://www.example.org/third"].compactMap { PostLink($0) }, words = ["apple", "banana", "cherry"]
    for (link, word) in zip(links, words) {
      inbox.add(link, read: PostText(title: "", page: "Glass cards. " + word))
      try await settle()
    }
    let names = words.map(note)
    check("three notes with one title: \(names)", names == ["Saved from Phone/Glass cards.md", "Saved from Phone/Glass cards 2.md", "Saved from Phone/Glass cards 3.md"])
    // The first one moves, and the second one gets its name.
    try manager.moveItem(at: file("Glass cards.md"), to: vault.appendingPathComponent("Ideas/Glass cards.md"))
    try manager.moveItem(at: file("Glass cards 2.md"), to: file("Glass cards.md"))
    check("the moved one is found: \(note("apple"))", note("apple") == "Ideas/Glass cards.md")
    check("the one with its old name is the second: \(note("banana"))", note("banana") == "Saved from Phone/Glass cards.md")
    // Shared again with other words, which go under the right note.
    _ = inbox.add("For my kitchen https://www.example.org/first")
    try await settle()
    check("new words go under the moved one", text(vault.appendingPathComponent("Ideas/Glass cards.md")).contains("For my kitchen") && !text(file("Glass cards.md")).contains("kitchen") && !text(file("Glass cards 3.md")).contains("kitchen"))
    // They give one a name and a title of their own.
    try manager.moveItem(at: file("Glass cards 3.md"), to: file("Cherry idea.md"))
    check("one with a new name is found: \(note("cherry"))", note("cherry") == "Saved from Phone/Cherry idea.md")
    // A note of their own takes the name of one they threw away.
    try manager.removeItem(at: file("Glass cards.md"))
    try Data("# Glass cards\n\nMy own banana words".utf8).write(to: file("Glass cards.md"))
    _ = inbox.add("Again for the party https://www.example.org/second")
    // What the page says is here already, so nothing is opened.
    inbox.add(links[1], read: PostText(title: "", page: "Glass cards. banana"))
    try await settle()
    check("their own note stays as it is", text(file("Glass cards.md")) == "# Glass cards\n\nMy own banana words")
    check("the one they threw away is written again: \(note("banana"))", note("banana") == "Saved from Phone/Glass cards 2.md")
    // It stays that way after a restart.
    let again = Inbox(folder.appendingPathComponent("shared.json"), drop: nil, keep: folder.appendingPathComponent("Original Files", isDirectory: true), preferences: preferences) { vault.appendingPathComponent("Swoop Memory", isDirectory: true) }
    check("the list knows all of that", Set(again.list.posts.compactMap(\.note).map { $0.replacingOccurrences(of: vault.path + "/", with: "") }) == ["Ideas/Glass cards.md", "Saved from Phone/Cherry idea.md", "Saved from Phone/Glass cards 2.md"])
    print(wrong == 0 ? "ALL PASSED" : "NOT PASSED: \(wrong)")
    if wrong > 0 { throw Problem("A post doesn’t find its note.") }
  }

  // MARK: The sign-in window

  /// What a site leaves once somebody signed in. No page has this path, so it is never sent.
  private static func cookie(for place: PostLink.Place, on site: String? = nil) -> HTTPCookie {
    let site = site ?? (place == .tiktok ? ".tiktok.com" : ".instagram.com")
    return HTTPCookie(properties: [.name: "sessionid", .value: "a-test", .domain: site, .path: "/only-a-test-of-swoop", .secure: "TRUE", .expires: Date(timeIntervalSinceNow: 3600)])!
  }
  private static func window(_ place: PostLink.Place) -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == "Sign In to " + place.title } }
  private static func find<T: NSView>(_ type: T.Type, in view: NSView?, _ fits: (T) -> Bool = { _ in true }) -> T? {
    if let view = view as? T, fits(view) { return view }
    for part in view?.subviews ?? [] { if let found = find(type, in: part, fits) { return found } }
    return nil
  }
  private static func shoot(_ window: NSWindow, _ file: URL) async throws {
    guard let view = window.contentView?.superview, let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Problem("There is no picture.") }
    view.cacheDisplay(in: view.bounds, to: image)
    // A page is drawn by a process of its own, so it is missing there.
    if let page = find(WKWebView.self, in: view), let seen = try? await page.takeSnapshot(configuration: nil), let context = NSGraphicsContext(bitmapImageRep: image) {
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = context
      seen.draw(in: page.convert(page.bounds, to: view))
      NSGraphicsContext.restoreGraphicsState()
    }
    try image.representation(using: .png, properties: [:])?.write(to: file)
  }
  /// WebKit only works at once while something of it shows. Without that, a busy Mac keeps it waiting.
  private static func blank() -> NSWindow {
    let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 200, height: 60), styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let page = WKWebView(frame: .zero)
    window.contentView = page
    window.orderFrontRegardless()
    page.loadHTMLString("Checking…", baseURL: nil)
    return window
  }
  /// `Swoop --check-sign-in FOLDER` opens the sign-in window for each site, and leaves pictures of it in that folder.
  /// Nothing is typed. A cookie that is never sent plays the person who signs in, in a store that only tests have.
  static func signIn(_ arguments: [String]) async throws {
    guard let path = arguments.first else { throw Problem("Say in which folder.") }
    let folder = URL(fileURLWithPath: path, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var wrong = 0
    setbuf(stdout, nil)
    func check(_ words: String, _ isRight: Bool) {
      if !isRight { wrong += 1 }
      print((isRight ? "right  " : "WRONG  ") + words)
      fflush(stdout)
    }
    func until(_ seconds: Double, _ isSo: () -> Bool) async throws -> Bool {
      let start = ProcessInfo.processInfo.systemUptime
      while ProcessInfo.processInfo.systemUptime - start < seconds {
        if isSo() { return true }
        try await Task.sleep(for: .milliseconds(200))
      }
      return isSo()
    }
    for place in SiteSignIn.places {
      let cookies = SiteSignIn.store(place).httpCookieStore, name = place.title + ": "
      var heard = [Bool]()
      // One from last time is over. It must not pass for a new one.
      await cookies.setCookie(cookie(for: place))
      check(name + "an old cookie is seen", await SiteSignIn.isIn(place))
      SiteSignIn.ask(place) { heard.append($0) }
      check(name + "the window opens", window(place) != nil)
      let site = find(WKWebView.self, in: window(place)?.contentView)
      _ = try await until(25) { site?.url.map(place.owns) == true && site?.isLoading == false }
      try await Task.sleep(for: .seconds(4))
      check(name + "the old cookie doesn’t count", window(place) != nil && heard.isEmpty)
      let host = site?.url?.host ?? "nothing"
      check(name + "it shows \(site?.url?.absoluteString ?? "nothing"), “\(site?.title ?? "")”", site?.url.map(place.owns) == true)
      check(name + "the address says so", find(NSTextField.self, in: window(place)?.contentView) { $0.stringValue == host } != nil)
      if let window = window(place) { try await shoot(window, folder.appendingPathComponent(place.title + ".png")) }
      SiteSignIn.ask(place) { heard.append($0) }
      check(name + "asking twice opens one window", NSApp.windows.filter { $0.isVisible && $0.title.hasPrefix("Sign In to") }.count == 1)
      await cookies.setCookie(cookie(for: place, on: ".example.com"))
      try await Task.sleep(for: .seconds(4))
      check(name + "another site’s cookie doesn’t count", window(place) != nil && heard.isEmpty)
      find(NSButton.self, in: window(place)?.contentView) { $0.title == "Cancel" }?.performClick(nil)
      check(name + "Cancel closes it, and they aren’t signed in", try await until(3) { window(place) == nil && heard == [false] })
      heard = []
      SiteSignIn.ask(place) { heard.append($0) }
      try await Task.sleep(for: .seconds(4))
      await cookies.setCookie(cookie(for: place))
      check(name + "it closes by itself once they are signed in", try await until(8) { window(place) == nil && heard == [true] })
      let page = blank()
      try await Task.sleep(for: .seconds(1))
      await SiteSignIn.end(place)
      check(name + "it can be over", await !SiteSignIn.isIn(place))
      await cookies.setCookie(cookie(for: place))
      await SiteSignIn.forget(place)
      let left = await SiteSignIn.store(place).dataRecords(ofTypes: SiteSignIn.kinds).count + cookies.allCookies().count
      check(name + "nothing is left after forgetting (\(left))", left == 0)
      page.close()
    }
    // Another site's window takes the place of this one.
    var first = [Bool](), second = [Bool]()
    SiteSignIn.ask(.instagram) { first.append($0) }
    SiteSignIn.ask(.tiktok) { second.append($0) }
    check("one window at a time", try await until(3) { window(.instagram) == nil && window(.tiktok) != nil && first == [false] })
    window(.tiktok)?.performClose(nil)
    check("its own button closes it too", try await until(3) { window(.tiktok) == nil && second == [false] })
    try await Task.sleep(for: .seconds(2))
    // What is left on the disk goes the next time Swoop starts.
    SiteSignIn.stores = [:]
    try await Task.sleep(for: .seconds(2))
    let last = blank()
    var isGone = false
    // macOS lets go of the last window a little later.
    for _ in 0..<8 where !isGone {
      SiteSignIn.tidy([])
      isGone = try await until(3) { SiteSignIn.places.allSatisfy { SiteSignIn.folder($0).map { !FileManager.default.fileExists(atPath: $0.path) } == true } }
    }
    check("starting again takes the rest away", isGone)
    last.close()
    print(wrong == 0 ? "ALL PASSED" : "NOT PASSED: \(wrong)")
    if wrong > 0 { throw Problem("The sign-in window isn’t right yet.") }
  }
}
