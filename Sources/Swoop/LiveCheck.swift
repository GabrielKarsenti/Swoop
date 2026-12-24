import AppKit
import Policy

/// Runs real commands with the app's own permissions: `open -n Swoop.app --args --check-live`.
/// `--check-browser` does the same in Chrome, with the user's own tabs and sign-ins.
/// The lists are fixed here. Accepting commands from arguments would let any program
/// borrow Swoop's access. Saves outcomes and Swoop's own messages, never window contents.
extension AppDelegate {
  private struct Step {
    let command: String
    let bundle: String?
    var title: String? = nil
    var reply: String? = nil
    /// The answer describes private content, so only pass or fail is saved.
    var hidden = false
  }
  private struct Entry: Encodable {
    let command: String
    let passed: Bool
    let message: String
    /// Bundle identifiers only: what was in front before and after the command.
    let before, after: String
    let seconds: Double
  }

  func checkLive(browser: Bool = false) async -> Bool {
    let chrome = "com.google.Chrome"
    let steps =
      browser
      ? [
        Step(command: "open chrome and open my gmail inbox", bundle: chrome, title: "inbox"),
        Step(command: "open starred", bundle: chrome, title: "starred"),
        Step(command: "what website is on my screen", bundle: chrome, hidden: true),
        Step(command: "how much usage do I have left in Claude?", bundle: chrome, hidden: true),
      ]
      : [
        Step(command: "ask what is 12 times 12", bundle: nil, reply: "144"),
        Step(command: "how much battery do I have left", bundle: nil, reply: "%"),
        Step(command: "open calculator", bundle: "com.apple.calculator"),
        Step(command: "press 7", bundle: "com.apple.calculator"),
        Step(command: "what number is on my screen", bundle: "com.apple.calculator", reply: "7"),
        Step(command: "open messages", bundle: "com.apple.MobileSMS"),
      ]
    var entries = [Entry]()
    for step in steps {
      // Open the pill first, as the shortcut does.
      show()
      let before = front
      let start = ProcessInfo.processInfo.systemUptime
      session.lastSeen = 0
      session.prompt = step.command
      session.submit()
      await session.job?.value
      var passed = !session.failed && !session.busy && session.proposal == nil
      if step.hidden {
        let answer = session.result.lowercased()
        passed =
          passed && session.lastSeen > 100 && !answer.isEmpty && !answer.contains("cannot see")
          && !answer.contains("can’t see") && !answer.contains("can't see")
      }
      if let reply = step.reply { passed = passed && session.result.lowercased().contains(reply) }
      if passed, let bundle = step.bundle { passed = await arrived(at: bundle, step.title) }
      entries.append(
        Entry(
          command: step.command, passed: passed,
          message: session.failed
            ? session.status : step.hidden
              ? "Answered from a picture with \(session.lastSeen) readable characters."
              : session.result,
          before: before, after: front,
          seconds: ((ProcessInfo.processInfo.systemUptime - start) * 10).rounded() / 10))
      if step.command == "open messages", !Spotlight.note.isEmpty {
        entries.append(
          Entry(
            command: "Spotlight", passed: Spotlight.note == "opened", message: Spotlight.note,
            before: before, after: front, seconds: 0))
      }
      session.stop("Ready on this Mac", preserveCache: true)
    }
    if !browser {
      entries.append(await checkTyping(in: "com.apple.TextEdit", name: "TextEdit"))
      if NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") != nil {
        entries.append(await checkTyping(in: "com.openai.codex", name: "ChatGPT"))
      }
      if Spotlight.note != "opened" {
        entries.append(
          Entry(
            command: "Spotlight layout", passed: true,
            message: await Spotlight.outline().joined(separator: "\n"), before: "", after: front,
            seconds: 0))
      }
    }
    hide()
    let encoder = JSONEncoder()
    encoder.outputFormatting = .prettyPrinted
    try? encoder.encode(entries).write(
      to: Worker.root.appendingPathComponent(browser ? "browser-check.json" : "live-check.json"), options: .atomic)
    return entries.allSatisfy(\.passed)
  }

  /// Open TextEdit through Spotlight and record how the panel is built, never its contents.
  func checkSpotlight() async -> Bool {
    let clock = ProcessInfo.processInfo
    let start = clock.systemUptime
    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
    let app = AppChoice(
      bundle: "com.apple.TextEdit", name: "TextEdit",
      url: url ?? URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
    let opened = await Spotlight.open(app) != nil
    let seconds = clock.systemUptime - start
    var lines = ["\(Spotlight.note) in " + String(format: "%.2f s", seconds)]
    if !opened { lines += await Spotlight.outline() }
    try? lines.joined(separator: "\n").write(
      to: Worker.root.appendingPathComponent("spotlight-check.txt"), atomically: true,
      encoding: .utf8)
    return opened
  }

  /// Open an app, type a line the way speech arrives, take part of it back, then remove it.
  /// TextEdit gets its own temporary file, so no document of the user's is touched.
  private func checkTyping(in bundle: String, name: String) async -> Entry {
    let start = ProcessInfo.processInfo.systemUptime
    let before = front
    func entry(_ passed: Bool, _ message: String) -> Entry {
      Entry(
        command: "type in " + name, passed: passed, message: message, before: before, after: front,
        seconds: ((ProcessInfo.processInfo.systemUptime - start) * 10).rounded() / 10)
    }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(
      "swoop-check-\(getpid()).txt")
    defer { try? FileManager.default.removeItem(at: file) }
    if bundle == "com.apple.TextEdit" {
      try? "".write(to: file, atomically: true, encoding: .utf8)
      guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
        return entry(false, "Missing app")
      }
      _ = try? await NSWorkspace.shared.open(
        [file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
      guard await arrived(at: bundle, file.deletingPathExtension().lastPathComponent) else {
        return entry(false, "The test file didn’t open")
      }
    }
    show()
    func settle() async {
      while session.pumping != nil { try? await Task.sleep(for: .milliseconds(20)) }
    }
    session.take([.write([.app(name)], field: bundle == "com.apple.TextEdit" ? nil : "prompt")])
    await settle()
    guard let typist = session.typist else {
      defer { session.stop() }
      return entry(false, session.status)
    }
    let ready = ProcessInfo.processInfo.systemUptime
    session.take([.text("Swoop"), .text(" typing"), .text(" check"), .pause, .settle, .text(" extra words"), .pause, .settle])
    await settle()
    let typed = ProcessInfo.processInfo.systemUptime - ready
    try? await Task.sleep(for: .milliseconds(250))
    let field = typist.target.app.element("AXFocusedUIElement")
    let first = field?.before(30)
    session.take([.scratch])
    await settle()
    try? await Task.sleep(for: .milliseconds(250))
    let second = field?.before(18)
    session.take([.scratch, .doneTyping])
    await settle()
    try? await Task.sleep(for: .milliseconds(250))
    let empty = field?.length
    let result = session.failed ? session.status : session.result
    session.stop()
    if bundle == "com.apple.TextEdit", let window = typist.target.app.element("AXFocusedWindow"),
      window.text("AXTitle").contains(file.deletingPathExtension().lastPathComponent)
    {
      if let close = window.element("AXCloseButton") {
        AXUIElementPerformAction(close, kAXPressAction as CFString)
      }
    }
    func same(_ text: String?, _ wanted: String) -> Bool {
      text?.replacingOccurrences(of: "\u{a0}", with: " ") == wanted
    }
    let passed = same(first, "Swoop typing check extra words")
    return entry(
      passed && same(second, "Swoop typing check"),
      "typed=\(passed) scratched=\(same(second, "Swoop typing check")) left=\(empty ?? -1) "
        + String(format: "typing=%.0f ms", typed * 1000) + " · " + result)
  }

  private var front: String {
    NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
  }

  /// Wait for the app to be in front and, for a page, for its title to change.
  private func arrived(at bundle: String, _ title: String?) async -> Bool {
    for _ in 0..<40 {
      if let target = Target(NSWorkspace.shared.frontmostApplication), target.bundle == bundle {
        guard let title else { return true }
        if let window = try? target.window(), window.text("AXTitle").lowercased().contains(title) {
          return true
        }
      }
      try? await Task.sleep(for: .milliseconds(250))
    }
    return false
  }
}
