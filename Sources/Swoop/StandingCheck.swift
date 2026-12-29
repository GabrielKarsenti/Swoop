import AppKit
import Policy

/// `Swoop --check-standing PART FOLDER ASKER.app ASKS.app` lets the part of Swoop that keeps watch look at
/// stand-ins for ChatGPT, macOS and Claude, and checks what it pressed and what it left alone. The parts are
/// “cards”, “chrome” (the same cards in Chrome's engine, which ChatGPT's app uses too), “covered” (a question
/// comes up while its window can't be seen), “apps”, “mac” and “claude”, and they can run at the same time.
/// “real” only counts what it sees in the real ChatGPT window and how long that takes. It writes down none
/// of the words there and presses nothing.
@MainActor
final class StandingCheck {
  /// Laid out like the ones in ChatGPT's app: what it is, the question, and then what it is about. The question is
  /// plain text there and no heading, so the name of a tool in it is a piece of its own.
  private struct Card {
    var label = "Terminal"
    /// It may come in pieces, with the name of a tool in the middle.
    var title = ["Allow ChatGPT to run this command?"]
    /// The command, which is one text there. Here it may also come in pieces.
    var code = [String]()
    /// The folder, the name, and the lines that come and go.
    var files = [[String]]()
    var buttons = ["Deny", "Allow once", "Approval options"]
    /// The buttons do nothing.
    var isStuck = false
    /// Shown inside a page within the page.
    var isInside = false
    /// It comes up this many seconds later.
    var delay = 0
    func html(_ report: String) -> String {
      func safe(_ text: String) -> String { text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing("\"", with: "&quot;") }
      func spans(_ pieces: [String], _ gap: String = "") -> String { pieces.map { "<span>" + safe($0) + "</span>" }.joined(separator: gap) }
      let ask = title.enumerated().map { $0.offset % 2 == 1 ? "<span style=font-weight:500>" + safe($0.element) + "</span>" : safe($0.element) }.joined()
      let words = "<div role=alert aria-atomic=true>" + (label.isEmpty ? "" : "<div><span>" + safe(label) + "</span></div>") + "<div><div>" + ask + "</div></div></div>"
      let command = (code.isEmpty ? "" : "<pre><code>" + spans(code, " ") + "</code></pre>") + files.map { "<div>" + spans($0) + "</div>" }.joined()
      let row = "<div>" + buttons.map { "<button onclick=\"tell('" + safe($0) + "')\">" + safe($0) + "</button>" }.joined() + "</div>"
      // A group of its own, since WebKit would mix a plain box with whatever stands beside it.
      let card = "<div role=group><div>" + words + "</div>" + command + row + "</div>"
      let script = "<script>function tell(name){" + report + (isStuck ? "" : ";document.getElementById('card').innerHTML='Done'") + "}</script>"
      // A long chat above it, with words that would be a danger inside the question.
      let chat = String(repeating: "<p>rm -rf is a dangerous command, so here is another way. Shall I look at the garden first?</p>", count: 400)
      let shell = "<!doctype html><title>Asker</title><style>main{height:120px;overflow:auto}</style><main>" + chat + "</main><footer><div id=card>"
      if isInside {
        let inner = "<div id=card>" + card + "</div>" + script.replacing("window.webkit", with: "parent.window.webkit").replacing("document.title", with: "parent.document.title").replacing("document.querySelector", with: "parent.document.querySelector")
        return shell + "<iframe width=500 height=300 srcdoc=\"" + safe(inner) + "\"></iframe></div></footer>"
      }
      if delay > 0 {
        return shell + "</div><div><button>Attach</button></div></footer><template id=later>" + card + "</template>" + script
          + "<script>setTimeout(()=>document.getElementById('card').append(document.getElementById('later').content.cloneNode(true)),\(delay * 1000));document.querySelector('main').scrollTop=900</script>"
      }
      return shell + card + "</div><div><button>Attach</button><textarea>notes</textarea></div></footer>" + script
    }
  }
  private let folder: URL
  private let isChrome: Bool
  private let overseer: Overseer
  private let process = Process()
  private var (lines, failed, number) = ([String](), 0, 0)
  /// What the person was told.
  private var news = [String]()
  private let start = ProcessInfo.processInfo.systemUptime

  static func run(_ arguments: [String]) async throws {
    guard arguments.count == 4 else { throw Problem("Say the part, the folder and the two stand-ins.") }
    guard AXIsProcessTrusted() else { throw Problem("No accessibility permission.") }
    let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)
    if arguments[0] == "real" { return try await look(folder) }
    let check = StandingCheck(folder, isChrome: ["chrome", "covered", "hidden", "long"].contains(arguments[0]))
    defer { check.finish() }
    switch arguments[0] {
    case "cards", "chrome": try await check.cards(arguments[2])
    case "covered", "long": try await check.covered(arguments[0] == "long" ? 400 : 12)
    case "hidden": try await check.hidden()
    case "apps": try await check.apps(arguments[2])
    case "mac": try await check.mac(URL(fileURLWithPath: arguments[3]))
    default: try await check.claude()
    }
    try check.restart()
  }
  private init(_ folder: URL, isChrome: Bool) {
    (self.folder, self.isChrome) = (folder, isChrome)
    overseer = Overseer(folder.appendingPathComponent("standing.json"))
    (overseer.chatGPT, overseer.mac) = (isChrome ? "com.google.Chrome" : "local.swoop.fixture.asker", "local.swoop.fixture.asks")
    overseer.claude = folder.appendingPathComponent("sessions", isDirectory: true)
    overseer.front = { nil }
    overseer.onNews = { [weak self] in self?.news.append($0) }
  }
  private func say(_ text: String) {
    lines.append(String(format: "%5.1f  ", ProcessInfo.processInfo.systemUptime - start) + text)
    try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
  }
  private func check(_ what: String, _ ok: Bool, _ more: String = "") {
    say((ok ? "ok    " : "WRONG ") + what + (more.isEmpty ? "" : "  [" + more + "]"))
    if !ok { failed += 1 }
  }
  private func finish() {
    overseer.stop()
    if process.isRunning { process.terminate() }
    say(failed == 0 ? "PASS" : "FAILED: \(failed)")
  }
  private func settle(_ seconds: Double, until done: () -> Bool) async throws {
    let end = ProcessInfo.processInfo.systemUptime + seconds
    while ProcessInfo.processInfo.systemUptime < end, !done() { try await Task.sleep(for: .milliseconds(100)) }
  }

  // MARK: The stand-in for ChatGPT

  private var window: AXUIElement? { Asking.windows(of: AXUIElementCreateApplication(process.processIdentifier)).first }
  /// Each part has its own, since they run at the same time and must not cover each other.
  private var place: (Int, Int) {
    switch folder.lastPathComponent {
    case "chrome": return (440, 36)
    case "hidden": return (870, 36)
    case "long": return (10, 36)
    default: return (1300, 36)
    }
  }
  private func open(_ asker: String, _ first: Card) async throws {
    if isChrome {
      process.executableURL = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
      process.arguments = [
        "--user-data-dir=" + folder.appendingPathComponent("chrome").path, "--no-first-run", "--no-default-browser-check", "--disable-sync", "--disable-background-networking", "--disable-component-update",
        "--window-position=\(place.0),\(place.1)", "--window-size=420,460", "--app=" + folder.appendingPathComponent("card.html").absoluteString,
      ]
    } else {
      process.executableURL = URL(fileURLWithPath: asker).appendingPathComponent("Contents/MacOS/Asker")
      process.arguments = [folder.path, folder.lastPathComponent == "apps" ? "600" : "20"]
    }
    (process.standardError, process.standardOutput) = (FileHandle.nullDevice, FileHandle.nullDevice)
    try show(first)
    try process.run()
    // Never any other copy of it, such as the person's own Chrome.
    overseer.only = process.processIdentifier
  }
  private func show(_ card: Card) throws {
    (number, news) = (number + 1, [])
    // Chrome has no way to write a file, so there the page's title says what was pressed.
    let report = isChrome ? "document.title='pressed: '+name+(document.hidden?' while hidden':'')+(document.querySelector('main').scrollTop>0?' at '+document.querySelector('main').scrollTop:'')" : "window.webkit.messageHandlers.press.postMessage(name)"
    try card.html(report).write(to: folder.appendingPathComponent("card.html"), atomically: true, encoding: .utf8)
    try "card\(number)".write(to: folder.appendingPathComponent("card"), atomically: true, encoding: .utf8)
    guard isChrome, process.isRunning else { return }
    // Another window of the same copy shows the new page.
    if let old = window?.element("AXCloseButton") { AXUIElementPerformAction(old, kAXPressAction as CFString) }
    let opener = Process()
    (opener.executableURL, opener.arguments) = (process.executableURL, process.arguments)
    (opener.standardError, opener.standardOutput) = (FileHandle.nullDevice, FileHandle.nullDevice)
    try opener.run()
  }
  private var did: [String] {
    if isChrome {
      return [window?.text("AXTitle") ?? ""].filter { $0.contains("pressed: ") }.map { ($0.components(separatedBy: "pressed: ").last ?? "").replacing(" - Google Chrome", with: "") }
    }
    let all = (try? String(contentsOf: folder.appendingPathComponent("pressed"), encoding: .utf8)) ?? ""
    return all.split(separator: "\n").filter { $0.hasPrefix("card\(number): ") }.map { String($0.dropFirst("card\(number): ".count)) }
  }
  private var all: String { (did + news).joined(separator: " | ") }

  private var approvals: Int { overseer.events.filter { $0.kind == .approved }.count }
  /// Shows the card and waits until Swoop pressed something or told the person about it.
  private func expect(_ what: String, _ card: Card, yes: String? = nil, because why: String = "") async throws {
    let before = approvals
    try show(card)
    try await judged(what, before, yes: yes, because: why)
  }
  private func judged(_ what: String, _ before: Int, yes: String?, because why: String = "", within seconds: Double = 14) async throws {
    try await settle(seconds) { !did.isEmpty || !news.isEmpty }
    // Long enough for a second press, or for telling it twice.
    try await Task.sleep(for: .seconds(2.5))
    let isRight = yes.map { did == [$0] && news.isEmpty && approvals == before + 1 } ?? (did.isEmpty && news.count == 1 && news[0].contains(why) && approvals == before && overseer.needs.count == 1)
    check(what, isRight, all + " \(approvals - before)")
  }
  /// Whether a button with this name is anywhere in the window, also in a page within the page.
  private func shows(_ name: String) -> Bool {
    var (queue, pos) = ([window].compactMap { $0 }, 0)
    while pos < queue.count, pos < 5000 {
      if queue[pos].text("AXRole") == "AXButton", queue[pos].label == name { return true }
      queue += queue[pos].attr("AXChildren") as? [AXUIElement] ?? []
      pos += 1
    }
    return false
  }
  private func cards(_ asker: String) async throws {
    let edit = ["Allow ChatGPT to edit the following file?"], yes = "Allow once"
    overseer.approve(.chatgpt)
    let before = approvals
    try await open(asker, Card(code: ["swift test --filter Garden"]))
    try await judged("a harmless command is approved once, with nothing to tell", before, yes: yes, within: 20)
    check("written under Lately", overseer.events.first.map { $0.detail.contains("swift test --filter Garden") } == true, overseer.events.first.map { $0.text + ": " + $0.detail } ?? "")
    try await expect("deleting is left alone, and told once with the reason", Card(code: ["rm -rf build"]), because: "deletes")
    try await expect("a command that isn’t known is left alone", Card(code: ["garden --water all"]), because: "don’t know")
    try await expect("the shell around it, and a title that ChatGPT wrote", Card(title: ["Look at what changed?"], code: ["/bin/zsh -lc 'git status --short && git diff'"]), yes: yes)
    // WebKit puts pieces together again, and ChatGPT's app doesn't use it.
    if isChrome {
      try await expect("a command in pieces is left alone", Card(code: ["git", "status"]), because: "don’t know")
      try await expect("a tool that only looks", Card(label: "Garden", title: ["Allow Garden to run ", "list_plants", " tool?"]), yes: yes)
      try await expect("a tool that changes something", Card(label: "Garden", title: ["Allow Garden to run ", "create_plant", " tool?"]), because: "change")
    }
    try await expect("the same question in one piece, which a server can write itself", Card(label: "Garden", title: ["Allow Garden to run list_plants tool?"]), because: "don’t know")
    try await expect("an edit, since its card doesn’t show a move", Card(label: "Edit files", title: edit, files: [["Sources", "/", "Garden.swift", "+12", "-3"]]), because: "moved")
    try await expect("an edit of a file that a program obeys", Card(label: "Edit files", title: edit, files: [["", "/", ".zshrc", "+1", "-0"]]), because: "settings")
    let last = approvals
    try show(Card(code: ["ls"], isInside: true))
    try await settle(10) { shows(yes) }
    check("a card in a page within the page is there", shows(yes))
    try await Task.sleep(for: .seconds(6))
    check("and is ignored", did.isEmpty && news.isEmpty && overseer.needs.isEmpty && approvals == last, all + " \(approvals - last)")
  }
  /// Something in front of the test window, on every Space.
  private func cover() -> NSWindow {
    let place = window?.bounds ?? CGRect(x: place.0, y: place.1, width: 420, height: 460)
    let height = NSScreen.screens.first?.frame.height ?? 0
    let cover = NSWindow(contentRect: NSRect(x: place.minX - 12, y: height - place.maxY - 12, width: place.width + 24, height: place.height + 24), styleMask: [.borderless], backing: .buffered, defer: false)
    cover.isReleasedWhenClosed = false
    (cover.backgroundColor, cover.level, cover.collectionBehavior) = (.darkGray, .floating, [.canJoinAllSpaces, .fullScreenAuxiliary])
    let words = NSTextField(wrappingLabelWithString: "Swoop tests something behind this. It goes away by itself.")
    words.textColor = .white
    words.frame = NSRect(x: 40, y: 200, width: 340, height: 60)
    cover.contentView?.addSubview(words)
    cover.orderFrontRegardless()
    return cover
  }
  /// The question comes up while nobody can see the window.
  private func covered(_ delay: Int) async throws {
    overseer.approve(.chatgpt)
    try await open("", Card(code: ["swift test"], delay: delay))
    try await settle(15) { overseer.sight == .seen }
    check("the window was seen once", overseer.sight == .seen)
    let cover = cover()
    defer { cover.orderOut(nil) }
    try await settle(Double(delay) - 4) { !did.isEmpty }
    check("nothing yet, and still seen after \(delay - 4) seconds", did.isEmpty && news.isEmpty && overseer.sight == .seen, all + " \(overseer.sight)")
    try await settle(20) { !did.isEmpty }
    check("answered while nobody can see it, and the chat stays where it was", did == ["Allow once while hidden at 900"], all)
  }
  /// It was covered before Swoop looked for the first time, so nothing can be read. That has to be said.
  private func hidden() async throws {
    let cover = cover()
    defer { cover.orderOut(nil) }
    try await open("", Card(code: ["swift test"], delay: 3))
    try await settle(12) { window?.bounds != nil }
    try await Task.sleep(for: .seconds(2))
    overseer.approve(.chatgpt)
    try await settle(30) { !news.isEmpty }
    check("told that it can’t be seen", news.count == 1 && news[0].contains("can’t see") && did.isEmpty, all)
    check("shown as waiting", overseer.needs.count == 1)
    cover.orderOut(nil)
    try await settle(15) { !did.isEmpty }
    check("answered once it was open", did == ["Allow once at 900"], all)
    try await settle(4) { overseer.needs.isEmpty }
    check("and nothing waits any more", overseer.needs.isEmpty && news.count == 1, all)
  }
  private func apps(_ asker: String) async throws {
    overseer.approve(.chatgpt)
    overseer.approve(.chatgpt, apps: ["Blender"])
    let buttons = ["Deny", "Allow this conversation", "Always allow"]
    try await open(asker, Card(label: "", title: ["Allow ChatGPT to use Blender?"], buttons: buttons))
    try await settle(20) { !did.isEmpty }
    check("an app the person picked", did == ["Allow this conversation"], all)
    try show(Card(label: "", title: ["Allow ChatGPT to use Harbor?"], buttons: buttons))
    try await settle(14) { !news.isEmpty }
    check("another app is left alone", did.isEmpty && news.count == 1, all)
    overseer.approve(.chatgpt, apps: [Standing.allApps])
    try show(Card(label: "", title: ["Allow ChatGPT to use Meadow?"], buttons: buttons))
    try await settle(20) { !did.isEmpty }
    check("with “All Apps”, an app nobody picked by name", did == ["Allow this conversation"], all)
    try show(Card(label: "", title: ["Allow ChatGPT to use Terminal?"], buttons: buttons))
    try await settle(14) { !news.isEmpty }
    check("with “All Apps”, Terminal is still left alone", did.isEmpty && news.count == 1, all)
    overseer.leave(.chatgpt, app: Standing.allApps)
    check("“All Apps” goes away again and the picked app stays", overseer.apps(.chatgpt) == ["Blender"])
    try show(Card(label: "", title: ["Allow ChatGPT to use Orchard?"], buttons: buttons))
    try await settle(14) { !news.isEmpty }
    check("and then other apps are left alone again", did.isEmpty && news.count == 1, all)

    overseer.pause(true)
    try show(Card(code: ["swift build"]))
    try await Task.sleep(for: .seconds(5))
    check("paused does nothing", did.isEmpty && news.isEmpty, all)
    overseer.pause(false)
    try await settle(14) { !did.isEmpty }
    check("and goes on after that", did == ["Allow once"], all)

    try show(Card(code: ["swift build -c release"], isStuck: true))
    try await settle(20) { !news.isEmpty }
    try await Task.sleep(for: .seconds(4))
    check("a button that doesn’t work is pressed three times at most", did.count == 3 && news.count == 1, "\(did.count) presses, " + news.joined(separator: " | "))
  }

  // MARK: macOS and Claude

  private func mac(_ asks: URL) async throws {
    func pop(_ kind: String) async throws {
      news = []
      let setup = NSWorkspace.OpenConfiguration()
      setup.activates = false
      _ = try await NSWorkspace.shared.open([URL(string: "swoopfixture://ask?page=quiet-" + kind)!], withApplicationAt: asks, configuration: setup)
      try await Task.sleep(for: .seconds(1))
    }
    var ended: String {
      guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "local.swoop.fixture.asks").first else { return "not running" }
      return (AXUIElementCreateApplication(app.processIdentifier).attr("AXWindows") as? [AXUIElement])?.first?.text("AXTitle") ?? "no window"
    }
    defer { NSRunningApplication.runningApplications(withBundleIdentifier: "local.swoop.fixture.asks").forEach { $0.terminate() } }
    // The first start of a new app takes a moment.
    try await pop("camera")
    try await settle(12) { ended == "Asking camera" }
    overseer.approve(.mac, apps: ["Meadow"])
    Access.use([])
    try await pop("files")
    try await Task.sleep(for: .seconds(4))
    check("nothing without the switch under Access", ended == "Asking files", ended)
    Access.use([.prompts])
    try await settle(12) { ended == "Allowed" }
    check("files, for an app the person picked", ended == "Allowed", ended)
    try await pop("network")
    try await settle(12) { ended == "Allowed" }
    check("the network, for an app the person picked", ended == "Allowed", ended)
    for (kind, what) in [("camera", "the camera is left alone"), ("files-Harbor", "another app is left alone"), ("control-Harbor", "controlling an app they didn’t pick is left alone"), ("password", "a password window is left alone")] {
      try await pop(kind)
      try await Task.sleep(for: .seconds(5))
      check(what, ended == "Asking " + kind && news.isEmpty, ended + " " + all)
    }
    overseer.approve(.mac, apps: ["Harbor"])
    try await pop("control-Harbor")
    try await settle(12) { ended == "Allowed" }
    check("controlling it once both are picked", ended == "Allowed", ended)
    for name in ["Meadow", "Harbor"] { overseer.leave(.mac, app: name) }
    check("without an app nothing is left to approve", overseer.apps(.mac) == nil)
    overseer.approve(.mac, apps: [Standing.allApps])
    try await pop("control-Harbor")
    try await settle(12) { ended == "Allowed" }
    check("with “All Apps”, controlling another app", ended == "Allowed", ended)
    try await pop("camera")
    try await Task.sleep(for: .seconds(5))
    check("with “All Apps”, the camera is still left alone", ended == "Asking camera", ended)
    overseer.leave(.mac, app: Standing.allApps)
    check("“All Apps” goes away again", overseer.apps(.mac) == nil)
  }
  /// A Claude Code chat that waits. The files look like Claude's own.
  private func claude() async throws {
    try FileManager.default.createDirectory(at: overseer.claude, withIntermediateDirectories: true)
    overseer.approve(.claude)
    check("approving for Claude can’t be set up", overseer.apps(.claude) == nil && overseer.tells(.claude))
    func chat(_ status: String, _ since: Int, pid: Int32 = getpid()) throws {
      let state: [String: Any] = [
        "pid": pid, "sessionId": "a1", "name": "Garden gate", "cwd": "/tmp", "status": status, "waitingFor": "permission prompt", "statusUpdatedAt": since, "updatedAt": since,
      ]
      try JSONSerialization.data(withJSONObject: state).write(to: overseer.claude.appendingPathComponent("\(pid).json"), options: .atomic)
    }
    try chat("waiting", 1_798_000_000_000)
    try await settle(10) { !news.isEmpty }
    try await Task.sleep(for: .seconds(4))
    check("told once that Claude waits", news.count == 1 && news[0].contains("Garden gate"), all)
    try chat("busy", 1_798_000_010_000)
    try await settle(6) { overseer.needs.isEmpty }
    check("and that it goes on", overseer.needs.isEmpty)
    overseer.front = { "com.anthropic.claudefordesktop" }
    try chat("waiting", 1_798_000_020_000)
    try await Task.sleep(for: .seconds(8))
    check("not at once while the person looks at Claude", news.count == 1 && overseer.needs.count == 1, all)
    overseer.front = { nil }
    try await settle(10) { news.count > 1 }
    check("the next question is new", news.count == 2, all)
    // Nobody has this number.
    try chat("busy", 1_798_000_030_000)
    try chat("waiting", 1_798_000_040_000, pid: 99_998)
    try await Task.sleep(for: .seconds(5))
    check("a chat that ended doesn’t wait", news.count == 2 && overseer.needs.isEmpty, all)
  }

  private func restart() throws {
    overseer.stop()
    let file = folder.appendingPathComponent("standing.json")
    let again = Overseer(file)
    let isSame = again.tasks.map(\.job) == overseer.tasks.map(\.job) && again.tasks.map(\.times) == overseer.tasks.map(\.times)
    check("it is all there after a restart", isSame && again.events.count == overseer.events.count && !again.isPaused, "\(again.tasks.count) tasks, \(again.events.count) events")
    let mode = (try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber)?.intValue
    check("only the person can read the file", mode == 0o600, String(mode ?? 0, radix: 8))
  }
  private static func look(_ folder: URL) async throws {
    var lines = [String]()
    for _ in 0..<5 {
      let start = ProcessInfo.processInfo.systemUptime
      let (found, sight) = await Task.detached { Asking.chatGPT() }.value
      lines.append(String(format: "looked in %.0f ms, %d questions, ", (ProcessInfo.processInfo.systemUptime - start) * 1000, found.count) + "\(sight)")
      try await Task.sleep(for: .seconds(1))
    }
    lines += Asking.shape()
    try lines.joined(separator: "\n").write(to: folder.appendingPathComponent("result.txt"), atomically: true, encoding: .utf8)
  }
}
