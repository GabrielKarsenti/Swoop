import AppKit
import Policy

/// A live chat that Swoop is holding for the user. It lasts until they stop it.
@MainActor
final class Chat {
  let target: Target
  let window: AXUIElement
  let host: String?
  /// Where messages are typed, and the page or window that shows the conversation.
  var box: AXUIElement?
  var root: AXUIElement?
  var log = ChatLog()
  /// Nothing to do until the other side writes.
  var waiting = false
  /// What Swoop says about the chat, such as a summary once its goal is met.
  var note = ""
  /// The app the user was in before Swoop went to the chat to answer.
  var back: NSRunningApplication?
  /// The last message put in the box, which a Send button may send.
  var last = ""
  private let awake: NSObjectProtocol

  init(_ target: Target, window: AXUIElement, host: String?) {
    self.target = target
    self.window = window
    self.host = host
    // The screen going to sleep would end the chat.
    awake = ProcessInfo.processInfo.beginActivity(
      options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled],
      reason: "Holding a chat for the user")
  }
  deinit { ProcessInfo.processInfo.endActivity(awake) }

  var place: String { host ?? target.name }
  func matches(_ current: Target, _ host: String?) -> Bool {
    current.pid == target.pid && (host == self.host || host == nil || self.host == nil)
  }
}

/// Reads the words of a conversation. Unlike a normal look it takes whole messages, also works
/// while the user is in another app, and never reads what is in a text box.
enum ChatReader {
  struct Page: Sendable {
    var lines = [String]()
  }
  private static let keys = [
    "AXRole", "AXHidden", "AXDescription", "AXTitle", "AXChildren", "AXSubrole",
  ]
  static func read(_ root: AXUIElement, budget: Double = 2.5) throws -> Page {
    var page = Page()
    var stack = [root]
    var seen = 0
    let start = ProcessInfo.processInfo.systemUptime
    // Depth first, so the lines come out in reading order.
    while let el = stack.popLast(), seen < 9000, page.lines.count < 1500,
      ProcessInfo.processInfo.systemUptime - start < budget
    {
      try Task.checkCancellation()
      seen += 1
      var result: CFArray?
      guard AXUIElementCopyMultipleAttributeValues(el, keys as CFArray, [], &result) == .success,
        let all = result as? [CFTypeRef], all.count == keys.count, let role = all[0] as? String,
        all[1] as? Bool != true
      else { continue }
      if ActionPolicy.fields.contains(role) || ActionPolicy.buttons.contains(role) && role != "AXLink"
        || ["AXSecureTextField", "AXMenu", "AXMenuBar", "AXToolbar", "AXScrollBar"].contains(role)
      {
        continue
      }
      if ["AXStaticText", "AXHeading"].contains(role) {
        var text = el.text("AXValue")
        if text.isEmpty { text = all[3] as? String ?? "" }
        if text.isEmpty { text = all[2] as? String ?? "" }
        if !text.isEmpty {
          add(text, to: &page)
          continue
        }
      }
      let children = all[4] as? [AXUIElement] ?? []
      if children.isEmpty, ["AXGroup", "AXCell", "AXRow"].contains(role), let text = all[2] as? String {
        // Some Mac apps describe a whole message this way.
        add(text, to: &page)
      }
      stack += children.prefix(400).reversed()
    }
    return page
  }
  private static func add(_ raw: String, to page: inout Page) {
    let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard !text.isEmpty, ActionPolicy.clean(text) else { return }
    page.lines.append(Chats.redact(String(text.prefix(2000))))
  }
  /// The outermost web page around a box, or nil outside a browser.
  static func page(around box: AXUIElement) -> AXUIElement? {
    var found: AXUIElement?
    var node = box.element("AXParent")
    for _ in 0..<80 {
      guard let el = node else { break }
      let role = el.text("AXRole")
      if role == "AXWebArea" { found = el }
      if role == "AXWindow" { break }
      node = el.element("AXParent")
    }
    return found
  }
  /// The page this window shows now.
  static func page(in window: AXUIElement) -> AXUIElement? {
    var queue = [window]
    var pos = 0
    while pos < queue.count, pos < 600 {
      let el = queue[pos]
      pos += 1
      if el.text("AXRole") == "AXWebArea" { return el }
      queue += (el.attr("AXChildren") as? [AXUIElement] ?? []).prefix(60)
    }
    return nil
  }
  static func host(of page: AXUIElement?) -> String? { (page?.attr("AXURL") as? URL)?.host }
}

@MainActor
extension Session {
  /// Show how the chat is going in the box under the bar.
  func showChat() {
    guard let pursuit, let chat = pursuit.chat else { return }
    var parts = [String]()
    if let question = pursuit.question { parts.append(question) } else if !chat.note.isEmpty { parts.append(chat.note) }
    let said = chat.log.tail(600, apart: "\n\n", tidy: true)
    if !said.isEmpty { parts.append(said) }
    let text = parts.joined(separator: "\n\n———\n\n")
    answered = true
    if result != text { result = text }
  }

  /// Get a chat message ready to type. The user's own request to chat covers sending it.
  func chat(_ text: String, into n: Int?, _ pursuit: Pursuit, id: UUID) async throws -> Proposal? {
    let message = Session.lines(ActionPolicy.broken(text))
    if let chat = pursuit.chat { try await bring(chat, pursuit, id: id) }
    refresh()
    guard let current = target, current.eligible, current.valid else {
      throw Problem("I can’t type in " + (target?.name ?? "this app") + ".")
    }
    let window = try current.window()
    let page = current.web ? ChatReader.page(in: window) : nil
    let host = ChatReader.host(of: page)
    let personal = Chats.personal(current.bundle, host)
    guard Chats.asked(pursuit.words, personal: personal) else {
      throw Problem(
        personal
          ? "The user didn’t clearly ask you to hold this chat by yourself. Use type, then send."
          : "The user didn’t ask you to hold a chat. Use type, then send, or tell them to say “start the chat”.")
    }
    if let why = Chats.problem(message, known: [pursuit.words, pursuit.facts, pursuit.chat?.log.tail(20_000) ?? ""].joined(separator: "\n"), said: pursuit.words) {
      throw Problem(why)
    }
    if let chat = pursuit.chat {
      guard chat.matches(current, host) else {
        throw Problem("This isn’t the chat you started, which is at " + chat.place + ". Go back to it, or use leave.")
      }
      guard chat.log.unanswered < 3 else { throw Problem("They haven’t answered yet. Use await.") }
    }
    expectedPID = current.pid
    expectedWindow = nil
    // The box by number, the one used before, the one with the cursor, or the best match.
    var view: ViewState
    var box: Found
    if let n {
      guard let seen = scene?.view, seen.target.pid == current.pid,
        let found = seen.entries.first(where: { $0.info.id == n })
      else { throw Problem("That number isn’t on this screen. Use the new list, or chat here.") }
      guard ActionPolicy.fields.contains(found.info.role) else { throw Problem("Item \(n) isn’t a text box.") }
      (box, view) = (found, seen)
    } else if let known = pursuit.chat?.box, let seen = try? ViewState(current, only: known), let found = seen.entries.first {
      (box, view) = (found, seen)
    } else if let focus = current.app.element("AXFocusedUIElement"), !Desktop.outsidePage(focus, in: current),
      ActionPolicy.fields.contains(focus.text("AXRole")), let seen = try? ViewState(current, only: focus), let found = seen.entries.first
    {
      (box, view) = (found, seen)
    } else {
      let step = try await self.box("message box", words: message, current: current, id: id)
      guard let found = step.box, let seen = step.state
      else { throw Problem("I don’t see where to write.") }
      (box, view) = (found, seen)
    }
    guard !Desktop.outsidePage(box.element, in: current), !Desktop.searching(box.element) else {
      throw Problem("“" + box.info.label + "” isn’t a message box.")
    }
    // Something the user wrote there is theirs.
    let held = box.element.text("AXValue").trimmingCharacters(in: .whitespacesAndNewlines)
    if !held.isEmpty, held != box.info.label, held != box.element.text("AXPlaceholderValue") {
      guard let last = pursuit.chat?.last, held == last else {
        throw Problem("The message box already has text the user may have written. Ask them about it.")
      }
      // It is the same message, typed before but not sent.
      if last == message {
        pursuit.post = .typed(message)
        return nil
      }
      throw Problem("Your last message is still in the box. Press its Send button first.")
    }
    if pursuit.chat == nil {
      let chat = Chat(current, window: view.window, host: host)
      chat.root = ChatReader.page(around: box.element) ?? page ?? view.window
      if let root = chat.root, let page = await read(root) { chat.log.start(with: page.lines) }
      try check(id)
      pursuit.chat = chat
      pursuit.freshPage = true
    }
    let chat = pursuit.chat!
    if CFEqual(chat.box ?? chat.window, box.element) == false { chat.box = box.element }
    chat.note = ""
    chat.last = message
    pursuit.post = .typed(message)
    return Proposal(
      action: .dictate, state: view, title: "Write in the chat", quick: quick,
      details: "Box · " + box.info.label + "\n\n" + message, box: box, words: message)
  }

  /// Send what was just typed in the chat, or note that it went.
  func post(_ pursuit: Pursuit, id: UUID) async throws -> Proposal? {
    guard let post = pursuit.post, let chat = pursuit.chat else { return nil }
    pursuit.post = nil
    // The step before this one failed, and the brain hears why.
    guard !pursuit.stale else { return nil }
    switch post {
    case .typed(let message):
      if chat.log.lines.isEmpty {
        // The first message of a chat gives the user a moment to stop it.
        answered = true
        result = "To " + chat.place + ":\n\n" + message
        guard try await countDown("Starting the chat", id) else { return try await takeBack(pursuit) }
      } else if !steering.isEmpty {
        return try await takeBack(pursuit)
      }
      try await letThemFinish(id)
      refresh()
      guard let current = target, current.pid == chat.target.pid else {
        throw Problem("The chat isn’t in front anymore. The message is typed but not sent.")
      }
      let view = try await snapshot(current, false)
      var field: (field: AXUIElement, label: String, text: String)?
      // The last letters may still be on their way.
      for _ in 0..<15 {
        field = Desktop.pending(in: current)
        if let text = field?.text, Self.same(text, message) { break }
        try await Task.sleep(for: .milliseconds(60))
      }
      guard let field, Self.same(field.text, message) else {
        throw Problem("The message box doesn’t hold what you wrote, so nothing was sent.")
      }
      var step = sending(in: current, view: view, field: field, key: Key("return")!)
      step.title = "Send in the chat"
      step.agreed = true
      pursuit.post = .pressed(message)
      return step
    case .pressed(let message):
      chat.log.sent(message)
      chat.last = ""
      chat.waiting = true
      pursuit.log = pursuit.log.filter { !$0.hasPrefix("did: Write in the chat") && !$0.hasPrefix("did: Send in the chat") }
      pursuit.drop()
      showChat()
      return nil
    }
  }
  private static func same(_ a: String, _ b: String) -> Bool {
    a.filter { !$0.isWhitespace } == b.filter { !$0.isWhitespace }
  }
  /// The user said something new before the message went out.
  private func takeBack(_ pursuit: Pursuit) async throws -> Proposal? {
    try? await pursuit.pen?.scratch()
    pursuit.chat?.last = ""
    pursuit.overtaken("chat", ", so the message was not sent and is out of the box")
    return nil
  }
  private func letThemFinish(_ id: UUID) async throws {
    while composing?() == true {
      try await Task.sleep(for: .milliseconds(100))
      try check(id)
    }
  }

  func read(_ root: AXUIElement) async -> ChatReader.Page? {
    let work = Task.detached(priority: .utility) { try ChatReader.read(root) }
    return await withTaskCancellationHandler {
      let page = try? await work.value
      return page?.lines.isEmpty == false ? page : nil
    } onCancel: {
      work.cancel()
    }
  }

  /// Bring the chat back to the front to answer, once the user pauses what they are doing.
  func bring(_ chat: Chat, _ pursuit: Pursuit, id: UUID) async throws {
    try await waitForPause(id, "I have a reply ready. I’ll send it when you pause.")
    refresh()
    if target?.pid != chat.target.pid {
      guard let app = NSRunningApplication(processIdentifier: chat.target.pid), !app.isTerminated, let url = app.bundleURL
      else { throw Problem("The chat’s app was closed. Tell the user.") }
      chat.back = NSWorkspace.shared.frontmostApplication
      status = "Answering the chat…"
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      config.promptsUserIfNeeded = false
      _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
      for _ in 0..<30 where NSWorkspace.shared.frontmostApplication?.processIdentifier != chat.target.pid {
        try await Task.sleep(for: .milliseconds(80))
        try check(id)
      }
      refresh()
    }
    if let front = chat.target.app.element("AXFocusedWindow"), !CFEqual(front, chat.window), chat.window.text("AXRole") == "AXWindow" {
      _ = AXUIElementPerformAction(chat.window, "AXRaise" as CFString)
      try await Task.sleep(for: .milliseconds(250))
    }
    expectedPID = chat.target.pid
    expectedWindow = nil
    // Another tab may be showing. Only the user knows which one to go back to.
    while let host = chat.host, let front = chat.target.app.element("AXFocusedWindow"),
      let now = ChatReader.host(of: ChatReader.page(in: front)), now != host
    {
      say("Go back to the chat’s tab and I’ll carry on.")
      if !steering.isEmpty { throw Problem("The chat’s tab isn’t showing, and the user said something new.") }
      try await Task.sleep(for: .milliseconds(700))
      try check(id)
      allow(150, id)
    }
  }
  private func say(_ text: String) { if status != text { status = text } }

  /// Watch the chat on this Mac until there is something new, or the user says something.
  /// Nothing is sent to Claude while waiting, and there is no time limit.
  func attend(_ chat: Chat, _ pursuit: Pursuit, id: UUID) async throws {
    watchdog?.cancel()
    defer { allow(150, id) }
    if let back = chat.back, let url = back.bundleURL, !back.isTerminated,
      NSWorkspace.shared.frontmostApplication?.processIdentifier == chat.target.pid
    {
      // Hand the Mac back to what the user was doing.
      let config = NSWorkspace.OpenConfiguration()
      config.activates = true
      _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
    chat.back = nil
    let began = ProcessInfo.processInfo.systemUptime
    var lost = 0
    showChat()
    while true {
      try check(id)
      if !steering.isEmpty {
        pursuit.question = nil
        chat.waiting = false
        return
      }
      let start = ProcessInfo.processInfo.systemUptime
      var read: ChatReader.Page?
      if let root = chat.root { read = await self.read(root) }
      try check(id)
      if let read {
        lost = 0
        let news = chat.log.read(read.lines, at: start)
        if !news.isEmpty {
          pursuit.news = news
          chat.waiting = false
          showChat()
          return
        }
      } else {
        lost += 1
        // The page was loaded again, or its window is gone.
        if chat.window.text("AXRole") != "AXWindow" {
          if lost > 4 {
            pursuit.log.append("the chat's window was closed. The chat is over")
            pursuit.over = true
            chat.waiting = false
            return
          }
        } else if let page = ChatReader.page(in: chat.window), ChatReader.host(of: page) == chat.host {
          chat.root = page
          chat.box = nil
        } else if chat.host == nil {
          chat.root = chat.window
        }
      }
      let quiet = start - began
      if pursuit.question != nil {
        say("I need your answer. Type it here or say it.")
      } else if lost > 4 {
        say("I can’t see the chat. Go back to its tab and I’ll carry on.")
      } else if chat.log.typing {
        say("They’re typing…")
      } else {
        say(quiet > 90 ? "Waiting for them · \(Int(quiet / 60) + (quiet > 90 && quiet < 120 ? 1 : 0)) min. Say or type stop to end." : "Waiting for their reply. Say or type stop to end.")
      }
      // Look often while something is happening and less when it is quiet. Slow pages get a rest.
      let took = ProcessInfo.processInfo.systemUptime - start
      let pause = max(quiet > 600 ? 2.5 : quiet > 90 ? 1.2 : 0.5, took * 2)
      for _ in 0..<max(1, Int(pause / 0.1)) where steering.isEmpty {
        try await Task.sleep(for: .milliseconds(100))
        try check(id)
      }
    }
  }

  /// Outside a chat, a question waits ten minutes for its answer.
  func waitForAnswer(_ pursuit: Pursuit, id: UUID) async throws {
    guard let question = pursuit.question else { return }
    watchdog?.cancel()
    defer { allow(150, id) }
    answered = true
    result = question
    status = "I need your answer. Type it here or say it."
    var left = 600.0
    var last = ProcessInfo.processInfo.systemUptime
    while steering.isEmpty {
      let now = ProcessInfo.processInfo.systemUptime
      // Only the time in which they could have answered counts, and not a pause.
      if !isHeld { left -= now - last }
      last = now
      guard left > 0 else {
        if ActionPolicy.secret(question) { unanswered = now }
        pursuit.over = true
        break
      }
      try await Task.sleep(for: .milliseconds(120))
      try check(id)
    }
    if !steering.isEmpty { result = "" }
    pursuit.question = nil
  }
}
