import AppKit
import Policy

/// A request the brain is working on: it looks, acts, checks and repeats until it is done.
@MainActor
final class Pursuit {
  let said: String
  var turns = 0
  /// What happened since the brain last looked.
  var log = [String]()
  var changes = [String]()
  var wantsPicture = false
  var answered = false
  var visited: URL?
  /// The box typed in last, so the user can keep talking into it.
  var pen: Typist?
  var read = false
  /// Everything the user has said for this request, and what memory says about it.
  var words: String
  var facts = ""
  /// The live chat this request is holding.
  var chat: Chat?
  enum Post { case typed(String), pressed(String) }
  /// A chat message on its way out.
  var post: Post?
  /// What the other side wrote since the brain last looked.
  var news = [String]()
  /// The chat was just found, so the brain hasn't seen what was in it.
  var freshPage = false
  /// Asked, and not answered yet.
  var question: String?
  /// Nothing more can happen, such as after the chat's window closed.
  var over = false
  /// Turns in this conversation with the brain. A long chat starts a new one now and then.
  var talk = 0
  /// Turns in a row in which nothing worked.
  var idle = 0
  private(set) var plan: Plan?
  private var queue = [Move]()
  private var taken = 0
  private var arrived: CheckedContinuation<Void, Never>?
  private(set) var replying = false
  private(set) var problem: Error?
  /// The steps that worked, for next time. Nil once something makes them a poor example.
  var trail: [Lessons.Did]? = []
  /// Buttons without a name that were found by looking: name, place, window, app.
  var named = [(String, CGPoint, CGRect, String, String)]()
  /// The app and page in front when it began.
  var front: String?
  var page: URL?
  /// The last step was hard to take back, so an “Are you sure?” may follow.
  var weighty = false
  /// What the screen showed before the last step.
  var before: Int?
  /// It drew on the screen, which is an answer of its own.
  var drew = false
  /// Pictures of every display, asked for with “look all”.
  var wantsDesktop = false
  /// The pictures the user pasted for it.
  var images = [PastedImage]()
  init(_ said: String) {
    self.said = said
    words = said
  }
  /// Ask again after the brain couldn't be reached.
  func again() {
    problem = nil
    replying = false
    troubled = true
    stale = false
    queue = []
    taken = 0
  }

  func expect() {
    troubled = false
    stale = false
    plan = nil
    problem = nil
    queue = []
    taken = 0
    replying = true
  }
  func arrive(_ partial: String) {
    guard replying else { return }
    let ready = Plan.ready(in: partial)
    guard ready.count > queue.count else { return }
    queue = ready
    wake()
  }
  func finish(_ result: Result<Plan, Error>) {
    replying = false
    switch result {
    case .success(let plan):
      self.plan = plan
      if plan.moves.count > queue.count { queue = plan.moves }
    case .failure(let error): problem = error
    }
    wake()
  }
  private func wake() {
    arrived?.resume()
    arrived = nil
  }
  /// The next move, as soon as it has arrived. Nil when the reply is over.
  func next() async throws -> Move? {
    while true {
      if let problem { throw problem }
      if taken < queue.count {
        taken += 1
        return queue[taken - 1]
      }
      guard replying else { return nil }
      await withCheckedContinuation { arrived = $0 }
    }
  }
  /// Skip what is left. The screen or the request changed.
  func drop() { taken = queue.count }
  /// The plan no longer fits the screen. Finish hearing it out, then make a new one.
  private(set) var stale = false
  func failed(_ step: String, _ why: String) {
    if log.last == "did: " + step { log.removeLast() }
    log.append("FAILED: " + step + ". " + why)
    trail = nil
    troubled = true
    stale = true
  }
  func outdated() { stale = true }
  /// Something went wrong since the last look, so this isn't finished yet.
  var troubled = false
  func settle() async throws {
    while replying { try await Task.sleep(for: .milliseconds(40)) }
    drop()
    stale = false
  }
  var left: Int { queue.count - taken }
}

@MainActor
extension Session {
  /// Use Claude for requests the built-in rules don't cover.
  var thinks: Bool {
    get { !preferences.bool(forKey: "neverThink") }
    set {
      preferences.set(!newValue, forKey: "neverThink")
      if !newValue { brain.cancel() }
    }
  }
  var canThink: Bool { thinks && brain.available }
  /// Send Claude a picture of the front window with every step, not only when it asks.
  var sees: Bool {
    get { !preferences.bool(forKey: "onlyWords") }
    set { preferences.set(!newValue, forKey: "onlyWords") }
  }
  /// Show each step on the screen for a moment before doing it.
  var showsSteps: Bool {
    get { preferences.bool(forKey: "showSteps") }
    set { preferences.set(newValue, forKey: "showSteps") }
  }
  /// Wait while the user is using the mouse or keyboard.
  var yields: Bool {
    get { !preferences.bool(forKey: "neverYield") }
    set { preferences.set(!newValue, forKey: "neverYield") }
  }

  /// The next step of the request, or nil when it is finished.
  func pursue(_ said: String, id: UUID) async throws -> Proposal? {
    let pursuit: Pursuit
    if let current = self.pursuit {
      pursuit = current
    } else {
      pursuit = Pursuit(said)
      pursuit.log = completed.map { "did: " + $0 }
      pursuit.front = target?.name
      if !completed.isEmpty { pursuit.trail = nil }
      self.pursuit = pursuit
      if yields { driver.start() }
    }
    while true {
      if let step = try await post(pursuit, id: id) { return step }
      if let chat = pursuit.chat, chat.waiting || pursuit.question != nil, !pursuit.stale {
        try await attend(chat, pursuit, id: id)
      } else if pursuit.chat == nil {
        if pursuit.question != nil { try await waitForAnswer(pursuit, id: id) }
        if !pursuit.over { try await yieldToUser(pursuit, id: id) }
      }
      if pursuit.over {
        result = pursuit.chat.map { $0.log.tail(1500, apart: "\n\n", tidy: true) } ?? result
        answered = !result.isEmpty
        if pursuit.chat != nil { notice = "The chat’s window was closed, so the chat is over." }
        endPursuit()
        return nil
      }
      if !steering.isEmpty {
        pursuit.changes += steering
        pursuit.trail = nil
        pursuit.words += "\n" + steering.joined(separator: "\n")
        // “Now text Sam too” is a new yes. “Make it shorter” isn't.
        if steering.contains(where: { Consent.read($0).verdict == .send }) { sentOnRequest = 0 }
        steering = []
        pursuit.outdated()
      }
      refresh()
      if pursuit.chat == nil, pursuit.turns > 0, pursuit.left > 0 || pursuit.replying, target?.pid != expectedPID {
        pursuit.log.append((target?.name ?? "Another app") + " is in front now")
        pursuit.troubled = true
        pursuit.outdated()
      }
      if pursuit.stale { try await pursuit.settle() }
      try check(id)
      if !pursuit.replying, pursuit.left == 0 {
        if let plan = pursuit.plan, pursuit.changes.isEmpty, pursuit.news.isEmpty, !pursuit.troubled, !plan.more {
          if let chat = pursuit.chat {
            // The brain has nothing to add for now. The chat stays open until the user ends it.
            if !plan.say.isEmpty { chat.note = plan.say }
            chat.waiting = true
            continue
          }
          if pursuit.weighty, let words = try await asksAgain(pursuit, id: id) {
            pursuit.log.append("a dialog is open now: “" + words + "”. The request isn't done until it is answered")
            pursuit.troubled = true
            continue
          }
          return try conclude(pursuit, plan)
        }
        try await consult(pursuit, id: id)
      }
      let move: Move
      do {
        guard let next = try await pursuit.next() else { continue }
        move = next
      } catch let error as Problem where pursuit.chat != nil {
        // A chat shouldn't end because Claude is busy. Wait and ask again.
        try await waitForBrain(error, pursuit, id: id)
        continue
      }
      try check(id)
      if pursuit.chat != nil { try await waitForPause(id, "You’re driving. I’ll carry on when you stop.") }
      refresh()
      do {
        if let step = try await prepare(move, pursuit, id: id) {
          pursuit.weighty = step.yes != nil
          pursuit.log.append("did: " + step.title)
          allow(150, id)
          return step
        }
      } catch let error as Problem {
        pursuit.failed(step(move), error.message)
      }
      try check(id)
      if self.pursuit == nil { return nil }
    }
  }
  /// The dialog a press opened, such as “Delete this note? This can't be undone.” Pressing Delete
  /// did nothing yet when one is open.
  private func asksAgain(_ pursuit: Pursuit, id: UUID) async throws -> String? {
    pursuit.weighty = false
    guard let current = target else { return nil }
    for pause in [150, 350] {
      try await Task.sleep(for: .milliseconds(pause))
      try check(id)
      guard let view = try? await snapshot(current, true, budget: 1.2) else { return nil }
      let buttons = view.entries.filter { ActionPolicy.buttons.contains($0.info.role) }.suffix(60)
      if let dialog = buttons.lazy.compactMap(\.element.dialog).first {
        return String(dialog.message.replacingOccurrences(of: "\n", with: " ").prefix(200))
      }
    }
    return nil
  }
  private func step(_ move: Move) -> String {
    switch move {
    case .press(let n): return "press \(n)"
    case .type(_, let n): return "type " + (n.map(String.init) ?? "here")
    case .rewrite(_, let n): return "rewrite " + (n.map(String.init) ?? "here")
    case .learn: return "learn"
    case .key(let key): return "key " + key.title
    case .open(let name): return "open " + name
    case .go(let url): return "go " + (url.host ?? "")
    case .menu(let path): return "menu " + path.joined(separator: " > ")
    case .chat: return "chat"
    default: return "that step"
    }
  }
  private func conclude(_ pursuit: Pursuit, _ plan: Plan) throws -> Proposal? {
    if pictures, ownsMemory {
      // Unnamed buttons that were found by looking are easier to find next time.
      for (name, spot, frame, app, bundle) in pursuit.named { mind.pin(name, at: spot, window: frame, app: app, bundle: bundle) }
    }
    if plan.say.isEmpty, plan.unknown.isEmpty, let trail = pursuit.trail, !trail.isEmpty {
      worked = (pursuit.said, trail, pursuit.front, pursuit.page)
    }
    if !plan.say.isEmpty {
      result = plan.say
      // “Sent the prompt.” is a report, not something to read.
      answered = !Notice.passes(plan.say, written: true, asked: pursuit.said)
      shareable = true
    } else if completed.isEmpty, pursuit.drew {
      result = "It’s marked on your screen."
    } else if completed.isEmpty, recording, plan.unknown.isEmpty {
      // The mic picked up something that wasn't meant for Swoop.
      overheard = true
    } else if completed.isEmpty {
      throw Problem("I’m not sure what to do with that. Say it another way.", gap: true)
    }
    if pursuit.read, answered, pursuit.images.isEmpty, pursuit.words == pursuit.said, let url = pursuit.visited.flatMap(Lessons.page), finds,
      pursuit.said.split(separator: " ").count > 2
    {
      try? notebook.found(pursuit.said, at: url)
    }
    if recording, let pen = pursuit.pen, Dictation.writes(pursuit.said) {
      // Still writing: the next words go straight into the box.
      pen.mark()
      typist = pen
      openBox = true
    }
    endPursuit()
    return nil
  }
  func endPursuit() {
    guard pursuit != nil else { return }
    if let lesson = untold {
      untold = nil
      if (try? notebook.save(shortcut: nil, note: lesson)) != nil { learned = "I’ll keep that in mind." }
    }
    pursuit = nil
    steering = []
    driver.stop()
    brain.fresh()
  }

  /// Wait for a moment when the user isn't using the mouse or keyboard elsewhere.
  func waitForPause(_ id: UUID, _ message: String) async throws {
    guard yields, driver.isOn, driver.idle < 0.9 else { return }
    status = message
    while driver.idle < 1.2 {
      try await Task.sleep(for: .milliseconds(120))
      try check(id)
      allow(150, id)
    }
  }
  /// Claude can't answer now, for example because its limit is used up. Try again when it can.
  private func waitForBrain(_ problem: Problem, _ pursuit: Pursuit, id: UUID) async throws {
    watchdog?.cancel()
    defer { allow(150, id) }
    showChat()
    status = problem.message + " I’ll carry on with the chat when it’s back."
    repeat {
      try await Task.sleep(for: .milliseconds(500))
      try check(id)
    } while !brain.available
    pursuit.again()
    pursuit.talk = 0
    brain.fresh()
    showChat()
  }
  /// The user has the mouse. Wait until they stop, then look at the screen again.
  private func yieldToUser(_ pursuit: Pursuit, id: UUID) async throws {
    guard yields, driver.isOn, driver.idle < 0.9 else { return }
    status = "You’re driving. I’ll carry on when you stop."
    while driver.idle < 1.5 {
      try await Task.sleep(for: .milliseconds(150))
      try check(id)
    }
    // Nothing planned yet means nothing to redo.
    guard pursuit.turns > 0, pursuit.left > 0 || pursuit.replying || pursuit.plan?.more == true else { return }
    pursuit.log.append("the user used the mouse or keyboard, so the screen may be different")
    pursuit.troubled = true
    pursuit.outdated()
  }

  /// Show the brain where things stand and start its reply.
  private func consult(_ pursuit: Pursuit, id: UUID) async throws {
    let chat = pursuit.chat
    pursuit.idle =
      pursuit.log.contains { $0.hasPrefix("did: ") } || !pursuit.news.isEmpty || !pursuit.changes.isEmpty
      ? 0 : pursuit.idle + 1
    guard chat != nil || pursuit.turns < 60, pursuit.idle < 10 else {
      if chat != nil {
        pursuit.idle = 0
        pursuit.question = "I’m stuck in this chat. What should I do next?"
        return
      }
      throw Problem("I’m going in circles, so I stopped. Try a smaller piece.")
    }
    allow(150, id)
    pursuit.turns += 1
    pursuit.talk += 1
    // The conversation so far makes each turn slower, so a long chat starts over with a summary.
    if chat != nil, pursuit.talk > 24 {
      brain.fresh()
      pursuit.talk = 1
    }
    let opening = pursuit.talk == 1
    refresh()
    status = pursuit.turns == 1 ? "Thinking…" : !pursuit.news.isEmpty ? "Reading their message…" : "Looking…"
    var scene: Scene?
    if let chat, target?.pid != chat.target.pid {
      // The user is in another app. The words of the chat are enough to answer it.
      scene = nil
    } else if let current = target, current.eligible, current.valid, access {
      expectedPID = current.pid
      expectedWindow = nil
      // Something was just opened or pressed, so give it a moment to finish drawing.
      let settle = pursuit.news.isEmpty && (pursuit.turns > 1 || !completed.isEmpty)
      if pursuit.turns == 1, !settle, let ahead = glance(at: current) {
        absorb(ahead)
        pursuit.before = ahead.mark
        scene = Scene(view: ahead, picture: nil, description: Self.describe(current, ahead))
      } else {
        scene = await look(current, settle: settle, id: id)
      }
    }
    try check(id)
    self.scene = scene
    var picture: Data?
    var desktop: (pictures: [(name: String, jpeg: Data)], windows: [String])?
    if pursuit.wantsDesktop {
      pursuit.wantsDesktop = false
      if looks, !live, !share { desktop = await Shot.desktop() } else { desktop = ([], []) }
    }
    let blind = scene?.view == nil || (scene?.view?.entries.count ?? 0) < 6
    if pursuit.wantsPicture || (blind && pursuit.turns > 1 && chat == nil), let current = target,
      let image = try? await contextImage(current, fresh: true, look: true)
    {
      picture = image.jpeg
      self.scene?.picture = image.rect
    } else if sees, looks, screen, chat == nil, !live, !share, let view = scene?.view, let current = target, current.pid == view.target.pid,
      current.eligible, !ActionPolicy.isTerminal(current.bundle),
      Access.allows(.secrets) || current.app.element("AXFocusedUIElement")?.protectedField != true
    {
      // Claude sees the window at every step, as it is now. It costs about a tenth of a second.
      #if LAB
        let began = ProcessInfo.processInfo.systemUptime
      #endif
      picture = await Shot.window(current.pid, at: view.frame)
      if picture != nil { self.scene?.picture = view.frame }
      #if LAB
        Lab.sent.append(String(format: "  picture %.2f s, %d KB", ProcessInfo.processInfo.systemUptime - began, (picture?.count ?? 0) / 1024))
      #endif
    }
    try check(id)
    // Claude remembers a picture for as long as this conversation lasts.
    let fresh = unsent
    unsent = []
    pursuit.images += fresh
    // What was done with a picture is no example for the same words without it.
    if !pursuit.images.isEmpty { pursuit.trail = nil }
    let pasted = (opening ? pursuit.images : fresh).suffix(PastedImage.most).compactMap(\.jpeg)
    let given = pasted.enumerated().map { i, data in (name: "PASTED IMAGE" + (pasted.count > 1 ? " \(i + 1)" : ""), jpeg: data) } + (desktop?.pictures ?? [])
    let wanted = pursuit.wantsPicture
    pursuit.wantsPicture = false
    if let page = scene?.view?.page { pursuit.visited = page }
    if pursuit.turns == 1 { pursuit.page = scene?.view?.page }
    if pursuit.turns > 1 { pursuit.read = true }

    var text = ""
    if opening {
      text += "SAID: " + (pursuit.turns == 1 ? pursuit.said : pursuit.words) + "\n"
      if !pasted.isEmpty, !broughtImages {
        text += "The pasted image is from an earlier request. Use it only if they mean it.\n"
      }
      if !recent.isEmpty { text += "EARLIER:\n" + recent.map { "- " + $0 }.joined(separator: "\n") + "\n" }
      let facts = mind.vault.brief(for: pursuit.said, app: target.flatMap { mind.vault.note(bundle: $0.bundle)?.name })
      pursuit.facts = facts
      if !facts.isEmpty { text += "MEMORY:\n" + facts + "\n" }
      if let lessons = notebook.lessons.context { text += "LESSONS:\n" + lessons.map { "- " + $0 }.joined(separator: "\n") + "\n" }
      if let url = notebook.lessons.route(for: pursuit.said) {
        text += "This was answered before at " + url.absoluteString + "\n"
      }
      text += Facts.today + "\n"
      if let chat, !chat.log.lines.isEmpty {
        text += "You are in the middle of a live chat at " + chat.place + ".\nTHE CHAT SO FAR:\n" + chat.log.tail(7000) + "\n"
      }
      if !pursuit.log.isEmpty { text += "ALREADY DONE:\n" + pursuit.log.map { "- " + $0 }.joined(separator: "\n") + "\n" }
    } else {
      text += "RESULT:\n" + (pursuit.log.isEmpty ? "- nothing happened yet" : pursuit.log.map { "- " + $0 }.joined(separator: "\n")) + "\n"
    }
    if let unknown = pursuit.plan?.unknown, !unknown.isEmpty {
      text += "These weren’t steps I know: " + unknown.joined(separator: "; ") + "\n"
    }
    if !pursuit.changes.isEmpty {
      text += "THE USER JUST SAID: " + pursuit.changes.joined(separator: " ") + "\n"
    }
    if !pursuit.news.isEmpty {
      text += "NEW IN THE CHAT:\n" + String(pursuit.news.map { "- " + $0 }.joined(separator: "\n").suffix(6000)) + "\n"
      if chat?.log.stuck == true { text += "They keep repeating themselves. Try something else, or ask the user.\n" }
    }
    if let question = pursuit.question { text += "You asked the user: " + question + " They haven’t answered yet.\n" }
    if wanted, picture == nil { text += "No picture is available.\n" }
    if let desktop {
      text += desktop.pictures.isEmpty ? "Pictures of the displays aren’t available.\n" : ""
      if !desktop.windows.isEmpty { text += "OPEN WINDOWS, front to back:\n" + desktop.windows.map { "- " + $0 }.joined(separator: "\n") + "\n" }
    }
    if picture != nil, let current = target, let area = self.scene?.picture { text += Album.hints(current.bundle, in: area) }
    if let chat, scene == nil {
      text += "FRONT: the chat at " + chat.place + " is behind another app. Write with chat here: TEXT and Swoop goes there.\n"
    } else if chat != nil, !opening, !wanted, !pursuit.freshPage, pursuit.log.isEmpty, let view = scene?.view {
      // The words are already above. What can be pressed is still useful, such as quick answers.
      text += Self.controls(view)
    } else {
      text += scene?.description ?? "FRONT: " + (target.map {
        $0.bundle == Bundle.main.bundleIdentifier ? "your own window, Swoop. Use open Swoop and set for it." : $0.name + ". I can’t read or control this app."
      } ?? "nothing")
    }
    pursuit.freshPage = false
    pursuit.log = []
    pursuit.changes = []
    pursuit.news = []
    pursuit.expect()
    let request = text
    let image = picture
    #if LAB
      Lab.sent.append("> " + request + (image == nil ? "" : "\n[picture]") + (given.isEmpty ? "" : "\n[" + given.map(\.name).joined(separator: ", ") + "]"))
      let asked = ProcessInfo.processInfo.systemUptime
    #endif
    Task {
      do {
        let reply = try await brain.ask(request, image: image, others: given) { partial in
          Task { @MainActor in pursuit.arrive(partial) }
        }
        #if LAB
          Lab.sent.append(String(format: "< %.2f s ", ProcessInfo.processInfo.systemUptime - asked) + reply)
        #endif
        guard let plan = Plan(reply) else { throw Problem("Claude’s answer didn’t make sense. Try again.") }
        pursuit.finish(.success(plan))
      } catch { pursuit.finish(.failure(error)) }
    }
  }

  // MARK: Drawing and lessons

  /// The part of the screen Claude means, by number or by its place in the picture.
  private func place(_ area: Move.Area) throws -> CGRect {
    switch area {
    case .item(let n):
      guard let found = scene?.view?.entries.first(where: { $0.info.id == n }) else {
        throw Problem("That number isn’t on this screen. Use the new list.")
      }
      return found.rect
    case .spot(let x, let y, let width, let height):
      guard let area = scene?.picture ?? scene?.view?.frame else { throw Problem("Look first.") }
      return CGRect(
        x: area.minX + area.width * x / 1000, y: area.minY + area.height * y / 1000, width: area.width * width / 1000,
        height: area.height * height / 1000
      ).intersection(area)
    }
  }
  private func draw(_ drawing: Move.Drawing, _ pursuit: Pursuit) throws {
    func spot(_ x: Double, _ y: Double) throws -> CGPoint {
      guard let area = scene?.picture ?? scene?.view?.frame else { throw Problem("Look first.") }
      return CGPoint(x: area.minX + area.width * x / 1000, y: area.minY + area.height * y / 1000)
    }
    switch drawing {
    case .ring(let area, let text): Sketch.add(.ring(try place(area), text))
    case .arrow(let from, let to, let text): Sketch.add(.arrow(try spot(from[0], from[1]), try spot(to[0], to[1]), text))
    case .note(let x, let y, let text): Sketch.add(.note(try spot(x, y), text))
    }
    pursuit.drew = true
    pursuit.trail = nil
    pursuit.log.append("did: drew it on the screen")
  }
  /// The user does this step. Swoop shows where and waits.
  private func teach(_ words: String, at rect: CGRect, _ pursuit: Pursuit, id: UUID) async throws {
    guard let current = target else { throw Problem("Nothing is in front.") }
    Desktop.clear()
    Sketch.add(.ring(rect, words), lesson: true)
    pursuit.drew = true
    pursuit.trail = nil
    status = words
    let pupil = Pupil()
    #if LAB
      Lab.sent.append("  lesson: \(words) at \(rect)")
      (Pupil.current, Pupil.place) = (pupil, rect)
    #endif
    watchdog?.cancel()
    defer {
      pupil.stop()
      Desktop.clear()
      allow(150, id)
    }
    let start = ProcessInfo.processInfo.systemUptime
    var happened = ""
    while happened.isEmpty {
      try await Task.sleep(for: .milliseconds(100))
      try check(id)
      let now = ProcessInfo.processInfo.systemUptime
      guard steering.isEmpty else { return }
      guard now - start < 900 else { throw Problem("The user hasn’t done this for 15 minutes. Stop here.") }
      refresh()
      if pupil.clicks.contains(where: rect.insetBy(dx: -14, dy: -14).contains) {
        happened = "the user clicked it"
      } else if target?.pid != current.pid {
        happened = (target?.name ?? "another app") + " is in front now"
      } else if pupil.typed > 0, now - pupil.typed > 2 {
        happened = "the user typed something"
      } else if pupil.scrolled > 0, now - pupil.scrolled > 0.7 {
        happened = "the user scrolled"
      }
    }
    pursuit.log.append("did: showed “" + words + "”, and " + happened)
    pursuit.outdated()
    try await Task.sleep(for: .milliseconds(350))
  }
  /// What runs later has to come from the user, so a page can't leave something behind.
  private func own(_ text: String?, _ said: String) throws {
    guard let text else { return }
    let spoken = Set(Vault.tokens(said))
    let words = Vault.tokens(text).filter { $0.count > 2 }
    guard words.filter(spoken.contains).count * 2 >= words.count else {
      throw Problem("Use the user’s own words for what happens later.")
    }
  }

  /// Something Swoop did to itself, for Claude and for the person.
  private func own(_ outcome: String?, _ pursuit: Pursuit) throws {
    guard let outcome else { throw Problem("That setting can’t be changed here.") }
    pursuit.trail = nil
    pursuit.log.append("did: " + outcome)
    completed.append(outcome.hasSuffix(".") ? String(outcome.dropLast()) : outcome)
  }

  /// Turn one move into a checked step. Small ones run here and return nil.
  private func prepare(_ move: Move, _ pursuit: Pursuit, id: UUID) async throws -> Proposal? {
    let said = pursuit.words
    let current = target
    func front() throws -> Target {
      guard let current, current.eligible, current.valid else {
        throw Problem("I can’t control " + (current?.name ?? "this app") + ".")
      }
      return current
    }
    /// The item with this number, on the same screen the brain saw.
    func item(_ n: Int) throws -> (Found, ViewState) {
      guard let view = scene?.view, view.target.pid == current?.pid,
        let found = view.entries.first(where: { $0.info.id == n })
      else { throw Problem("That number isn’t on this screen. Use the new list.") }
      return (found, view)
    }
    switch move {
    case .look:
      pursuit.wantsPicture = true
      return nil
    case .survey:
      pursuit.wantsDesktop = true
      return nil
    case .draw(let drawing):
      try draw(drawing, pursuit)
      return nil
    case .teach(let area, let words):
      try await teach(words, at: try place(area), pursuit, id: id)
      return nil
    case .watch(let wish, let then):
      let current = try front()
      try own(then, said)
      try waiting.add(try Vigil(wish, then: then, target: current))
      pursuit.trail = nil
      pursuit.log.append("did: started watching")
      completed.append("Watching " + current.name + ". I’ll tell you when " + wish)
      return nil
    case .later(let later):
      try own(later.text, said)
      let set = try waiting.add(later)
      pursuit.trail = nil
      pursuit.log.append("did: " + set)
      completed.append(set)
      return nil
    case .wait:
      status = "Waiting…"
      try await Task.sleep(for: .milliseconds(700))
      return nil
    case .chat(let text, let n): return try await chat(text, into: n, pursuit, id: id)
    case .await:
      guard let chat = pursuit.chat else { throw Problem("No chat is open. Use wait for a slow page.") }
      chat.waiting = true
      return nil
    case .ask(let question):
      pursuit.question = question
      pursuit.log.append("asked the user: " + question)
      NSSound(named: "Glass")?.play()
      return nil
    case .leave:
      guard pursuit.chat != nil else { return nil }
      pursuit.chat = nil
      pursuit.question = nil
      pursuit.log.append("left the chat")
      return nil
    case .keep(let note, let text):
      // A page could try to plant a “fact”. Only the user's own words may be saved.
      let own = Set(Vault.tokens(said))
      let words = Vault.tokens(text).filter { $0.count > 2 }
      guard words.filter(own.contains).count * 2 >= words.count, !words.isEmpty else {
        throw Problem("Only save what the user said themselves.")
      }
      let saved = try mind.remember(text, in: note)
      pursuit.log.append("saved: " + saved)
      learned = learned.isEmpty ? "Saved to my memory." : learned
      return nil
    case .learn(let text):
      guard finds, Lessons.savable(text) else { return nil }
      // As with facts, the page can't plant one: some of it has to be in what the user said.
      let own = Set(Vault.tokens(pursuit.words))
      guard !Vault.tokens(text).filter({ $0.count > 3 && own.contains($0) }).isEmpty else {
        throw Problem("Only save what the user said themselves.")
      }
      try notebook.save(shortcut: nil, note: text)
      pursuit.log.append("learned: " + text)
      learned = "I’ll remember: " + text
      untold = nil
      return nil
    case .set(let setting, let on):
      // The screen can't talk Swoop into this. The request has to be about that switch.
      guard setting.fits(said) else { throw Problem("Only change a setting the user asked for.") }
      try own(onSetting?(setting, on), pursuit)
      return nil
    case .reach(let reach):
      guard OwnReach.fits(said) else { throw Problem("Only change your access when the user asked for that.") }
      try own(onReach?(reach), pursuit)
      return nil
    case .open(let name):
      if let page = Hub.parse("open " + Rules.normal(name)) {
        onYield?()
        onHub?(page)
        pursuit.log.append("did: opened Swoop’s own window")
        completed.append(page == .home ? "Opened Swoop" : "Opened Swoop’s " + page.rawValue)
        return nil
      }
      if let current, Rules.normal(name) == Rules.normal(current.name), !current.windowless { return nil }
      if let step = try await app(named: name, current: current) { return step }
      throw Problem("There’s no app called " + name + ".")
    case .go(let url):
      let known = Set(mind.vault.notes.flatMap(\.facts).flatMap(\.links).compactMap { $0.host?.lowercased() })
      let onPage = scene?.view?.entries.contains { $0.link == url } == true
      guard onPage || Move.mayVisit(url, said: said, known: known) else {
        throw Problem("I only open sites you name, well-known ones or ones in my memory. Search Google instead.")
      }
      pursuit.visited = url
      return try visit(url, in: current.flatMap { Sites.known.contains($0.bundle) ? $0.bundle : nil } ?? "com.google.Chrome")
    case .project(let name, let want): return try recall(.project(name, want), current: current)
    case .press(let n):
      _ = try front()
      let (found, view) = try item(n)
      return try step(on: found, in: view, said: said)
    case .point(let x, let y, let name):
      let current = try front()
      guard let area = scene?.picture ?? scene?.view?.frame else { throw Problem("Look first.") }
      let point = CGPoint(x: area.minX + area.width * x / 1000, y: area.minY + area.height * y / 1000)
      let view = try await snapshot(current, false)
      guard view.frame.contains(point) else { throw Problem("That spot is outside the window.") }
      // What is really there counts, not only what the brain called it.
      var label = name
      let real = Desktop.control(at: point, in: current)
      if let real, !real.label.isEmpty {
        label = real.label
        if ActionPolicy.care(label: name).rawValue > ActionPolicy.care(label: real.label).rawValue { label = name }
      }
      Desktop.highlight(CGRect(x: point.x - 18, y: point.y - 16, width: 36, height: 32))
      var step = Proposal(
        action: .click(label), state: view, title: "Click “" + label + "”",
        explicit: true, quick: quick, details: "Found by looking", spot: point,
        named: real?.label.isEmpty == true && view.page == nil ? name : nil)
      step.weigh(label, around: real?.element.dialog?.message ?? "", dialog: real?.element.dialog != nil)
      if step.yes == .send { step.details = Desktop.pending(in: current)?.text ?? label }
      // The price is somewhere else in the window.
      if step.yes == .pay { step.price = Deed.total(label, on: scene?.view?.lines ?? []) }
      return step
    case .rewrite(let text, let n):
      guard var step = try await prepare(.type(text, into: n), pursuit, id: id) else { return nil }
      if let focus = step.box?.element, let current = step.state?.target, Desktop.shell(focus, in: current) {
        throw Problem("Type a new command instead.")
      }
      // Text the brain hasn't seen, or not all of, must not be lost.
      if let old = step.box?.element, let size = old.length, size > 1 {
        let focus = step.state?.target.app.element("AXFocusedUIElement")
        guard let focus, CFEqual(focus, old) else { throw Problem("That box already has text. Press it first and read it.") }
        guard size <= 3000 else { throw Problem("The text is too long to rewrite in one go. Ask the user to select the part to change.") }
      }
      step.replaces = true
      step.title = "Rewrite the text in " + (step.state?.target.name ?? "the box")
      return step
    case .type(let text, let n):
      let current = try front()
      let words = Session.lines(text)
      guard ActionPolicy.clean(words.replacingOccurrences(of: "\n", with: " ")), words.count <= 4000 else { throw Problem("I can’t type that text.") }
      if let focus = current.app.element("AXFocusedUIElement"), Desktop.shell(focus, in: current) {
        guard Access.allows(.passwordBoxes) || !Desktop.asksPassword(Desktop.lastLine(focus)) else {
          throw Problem("The terminal is asking for a password. The user has to type it.")
        }
        guard !words.contains("\n") else { throw Problem("In a terminal, type one command at a time, then use send to run it.") }
      }
      if let n {
        let (found, view) = try item(n)
        guard ActionPolicy.fields.contains(found.info.role) else { throw Problem("Item \(n) isn’t a text box.") }
        return typing(words, in: found, view, current)
      }
      if let focus = current.app.element("AXFocusedUIElement"),
        ActionPolicy.fields.contains(focus.text("AXRole")),
        let view = try? ViewState(current, only: focus), let found = view.entries.first
      {
        return typing(words, in: found, view, current)
      }
      return try await box(nil, words: words, current: current, id: id)
    case .listen(let n):
      let current = try front()
      endPursuit()
      sequence = []
      openBox = true
      if let n, let view = scene?.view, let found = view.entries.first(where: { $0.info.id == n }),
        ActionPolicy.fields.contains(found.info.role)
      {
        return typing("", in: found, view, current)
      }
      return try await box("prompt", words: "", current: current, id: id)
    case .key(let key): return try await pressing(key, said: said, in: front())
    case .menu(let path):
      let current = try front()
      let view = try await snapshot(current, false)
      let found = try Desktop.menu(path, in: current)
      var step = Proposal(
        action: .pick(path), state: view, title: "Choose " + path.joined(separator: " › "),
        menuItem: found, explicit: true, quick: quick,
        details: "Menu item")
      if step.decision == .confirm { step.weigh(path.last ?? "") }
      return step
    case .scroll(let across, let down):
      let current = try front()
      let view = try await snapshot(current, false)
      if across == 0 {
        var step = Proposal(
          action: .scroll(down > 0 ? 1 : -1), state: view, title: down > 0 ? "Scroll up" : "Scroll down",
          quick: quick)
        step.amount = abs(down)
        return step
      }
      return Proposal(
        action: .key(Key(across > 0 ? "left" : "right")!), state: view, title: "Scroll across", quick: quick)
    case .send(let n):
      try mayStillSend(said)
      let current = try front()
      if let n {
        let (found, view) = try item(n)
        guard var step = try? control(found, in: view, explicit: true) else {
          throw Problem("I can’t press that.")
        }
        if step.deed == nil { step.weigh(found.info.label, dialog: found.element.dialog != nil) }
        if step.yes == nil { step.yes = .send }
        if step.yes == .send { step.details = Desktop.pending(in: current)?.text ?? found.info.label }
        // The chat message that Return didn't send. The user's request to chat covers it.
        if let chat = pursuit.chat, !chat.last.isEmpty, current.pid == chat.target.pid,
          ["send", "send message", "submit"].contains(Rules.normal(found.info.label)),
          let box = chat.box, box.text("AXValue").contains(chat.last)
        {
          step.agreed = true
          pursuit.post = .pressed(chat.last)
        }
        return step
      }
      let view = try await snapshot(current, false)
      let field = Desktop.pending(in: current)
      if field == nil, current.app.element("AXFocusedUIElement").map({ Desktop.shell($0, in: current) }) == true {
        throw Problem("The terminal is asking for a password. The user has to type it.")
      }
      if let field, Desktop.outsidePage(field.field, in: current) {
        throw Problem("The cursor is in the browser’s own bar, not in a message. Press the message box first.")
      }
      return sending(in: current, view: view, field: field, key: Key("return")!)
    case .delete(let n):
      let current = try front()
      if let n {
        let (found, view) = try item(n)
        guard ActionPolicy.buttons.contains(found.info.role) else {
          // A row or a file: select it, then press its delete control.
          throw Problem("Item \(n) can’t be pressed. Select it, then use its Delete button or menu.")
        }
        var step = Proposal(
          action: .press(found.info.id), state: view, title: "Press “" + found.info.label + "”",
          details: found.info.label, said: nil)
        guard step.decision == .confirm else { throw Problem("Item \(n) isn’t a delete button. Use a Delete button or menu item.") }
        step.weigh(found.info.label, around: found.element.dialog?.message ?? "", dialog: found.element.dialog != nil)
        step.yes = .delete
        step.deed = .delete
        return step
      }
      let view = try await snapshot(current, false)
      guard Desktop.pending(in: current) == nil else { throw Problem("The cursor is in a text box, so Delete would only erase a letter.") }
      var step = Proposal(
        action: .key(Key("delete")!), state: view, title: "Delete", quick: quick,
        details: "Deletes what is selected in " + current.name)
      step.yes = .delete
      step.deed = .delete
      return step
    }
  }
  private func typing(_ words: String, in found: Found, _ view: ViewState, _ current: Target) -> Proposal {
    Proposal(
      action: .dictate, state: view, title: "Type in " + current.name, quick: quick,
      details: "Box · " + found.info.label + shown(words, in: found), box: found, words: words)
  }
  /// Press a listed item. Rows and text are clicked, since many apps give them no press action.
  func step(on found: Found, in view: ViewState, said: String) throws -> Proposal {
    let role = found.info.role
    if ActionPolicy.fields.contains(role) || (ActionPolicy.buttons.contains(role) && found.element.pressable) {
      let label = found.info.label
      var step = try control(found, in: view, explicit: true, said: label)
      if step.decision == .blocked { throw Problem("“" + label + "” is something the user has to press.") }
      if step.yes == nil, Deed.generic(label), let dialog = found.element.dialog {
        step.weigh(label, around: dialog.message, dialog: true)
        if step.yes != nil { step.details = String(dialog.message.prefix(300)) }
      }
      if step.yes == .send { step.details = Desktop.pending(in: view.target)?.text ?? label }
      return step
    }
    let point = CGPoint(x: found.rect.midX, y: found.rect.midY)
    guard view.frame.contains(point) else { throw Problem("That item is out of view. Scroll first.") }
    Desktop.highlight(found.rect)
    return Proposal(
      action: .click(found.info.label), state: view, title: "Click “" + found.info.label + "”",
      explicit: true, quick: quick, details: Thinking.title(role), spot: point)
  }
  func pressing(_ key: Key, said: String, named: Bool = false, in current: Target) async throws -> Proposal {
    let view = try await snapshot(current, false)
    let field = Desktop.pending(in: current)
    let care = key.care(inField: field != nil, searching: field.map { Desktop.searching($0.field) } ?? false)
    var step = Proposal(action: .key(key), state: view, title: "Press " + key.title, quick: quick)
    switch care {
    case .free: break
    case .asked(let words):
      guard named || !Set(Rules.normal(said).split(separator: " ").map(String.init)).isDisjoint(with: words) else {
        throw Problem("The user didn’t ask for " + key.title + ".")
      }
    case .send:
      try mayStillSend(said)
      step = sending(in: current, view: view, field: field, key: key)
    case .delete:
      step.yes = .delete
      step.deed = .delete
      step.details = "Deletes what is selected in " + current.name
    case .act(let deed):
      step.yes = deed.assent
      step.deed = deed
      step.details = key.title + " in " + current.name
    }
    return step
  }
  /// A step that sends what is in the box, once the user says “send it”.
  private func mayStillSend(_ said: String) throws {
    if Consent.read(said).verdict == .hold {
      throw Problem("The user wants to see it first. Leave it written in the box, don’t send it, and finish.")
    }
  }
  func sending(
    in current: Target, view: ViewState, field: (field: AXUIElement, label: String, text: String)?, key: Key
  ) -> Proposal {
    let shell = field.map { Desktop.shell($0.field, in: current) } ?? false
    var step = Proposal(
      action: .send, state: view, title: (shell ? "Run this in " : "Send in ") + current.name, quick: quick,
      details: field.map { $0.text.isEmpty ? "The box is empty" : $0.text } ?? "Return in " + current.name,
      yes: shell ? .act : .send, key: key)
    if shell { step.deed = .run }
    return step
  }

  /// An installed app by name, through the memory's other names too.
  func app(named name: String, current: Target?) async throws -> Proposal? {
    let vault = mind.vault
    let bundle = vault.note(named: name)?.bundle
    let found = await Task.detached {
      let apps = AppInventory.installed()
      if let bundle, let app = apps.first(where: { $0.bundle == bundle && $0.eligible }) { return [app] }
      let exact = AppChoice.matching(name, in: apps)
      return exact.isEmpty ? AppChoice.matching(Sites.name(name), in: apps) : exact
    }.value
    guard found.count < 2 else { throw Problem("Several apps are called " + name + ".") }
    if let app = found.first { return launch(app) }
    if let title = AppInventory.offLimits(name) {
      throw Problem(title + " is off limits for me. Open it yourself.")
    }
    if let site = Sites.find(name) { return try visit(site.url, in: site.browser ?? current?.bundle) }
    return nil
  }
}

/// The screen as the brain sees it: a numbered list of what can be used.
struct Scene {
  var view: ViewState?
  var picture: CGRect?
  let description: String
}

@MainActor
extension Session {
  /// Read the window, waiting for a page that is still changing.
  private func look(_ current: Target, settle: Bool, id: UUID) async -> Scene {
    let limit = ProcessInfo.processInfo.systemUptime + (settle ? (current.web ? 5 : 2) : 0)
    var last: ViewState?
    var count = -1
    #if LAB
      let began = ProcessInfo.processInfo.systemUptime
      var scans = 0
      defer { Lab.sent.append(String(format: "  look %.2f s, %d scans, %d items", ProcessInfo.processInfo.systemUptime - began, scans, last?.entries.count ?? -1)) }
    #endif
    if current.windowless, current.bundle != "com.apple.finder",
      let url = NSRunningApplication(processIdentifier: current.pid)?.bundleURL
    {
      try? await Desktop.reopen(url)
    }
    // What the last step started from. Until that changes, the step may still be under way.
    let before = pursuit?.before
    let patience = ProcessInfo.processInfo.systemUptime + (current.web ? 0.55 : 0.3)
    if settle { try? await Task.sleep(for: .milliseconds(current.web ? 90 : 60)) }
    while true {
      guard run == id, !Task.isCancelled else { break }
      if let view = try? await snapshot(current, true, budget: settle ? 3.2 : 1.4) {
        last = view
        #if LAB
          scans += 1
        #endif
        // Clocks, badges and ads keep changing on a busy page, so nearly the same is enough.
        let steady = abs(view.entries.count - count) <= view.entries.count / 25
        let moved = before == nil || view.mark != before || ProcessInfo.processInfo.systemUptime > patience
        if !settle || (steady && count > 3 && view.loaded && moved) { break }
        count = view.entries.count
      }
      guard ProcessInfo.processInfo.systemUptime < limit else { break }
      try? await Task.sleep(for: .milliseconds(110))
    }
    if !settle, current.web, last.map({ $0.page == nil || !$0.loaded }) != false, run == id, !Task.isCancelled {
      // The page isn't readable yet, so take the longer look.
      return await look(current, settle: true, id: id)
    }
    if let last { absorb(last) }
    pursuit?.before = last?.mark
    return Scene(view: last, picture: nil, description: Self.describe(current, last))
  }
  /// Look at the front window while the user finishes talking or typing, so the first step of a
  /// request doesn't wait for it. Kept for two seconds and only in memory.
  func peek(_ words: String) {
    let now = ProcessInfo.processInfo.systemUptime
    guard canThink, mode == .auto, !busy, proposal == nil, !live, !share, access, peeking == nil,
      peeked?.words != words || now - (peeked?.time ?? 0) > 2,
      let front = Target(NSWorkspace.shared.frontmostApplication), front.eligible, front.valid
    else { return }
    peeking = Task {
      defer { peeking = nil }
      let view = try? await Task.detached(priority: .userInitiated) {
        try ViewState(front, scan: true, budget: 1.4)
      }.value
      peeked = (words, view, ProcessInfo.processInfo.systemUptime)
    }
  }
  private func glance(at current: Target) -> ViewState? {
    defer { peeked = nil }
    guard let (_, view, time) = peeked, let view, ProcessInfo.processInfo.systemUptime - time < 2,
      view.target.pid == current.pid, view.loaded || !current.web, !current.web || view.page != nil,
      let window = try? current.window(), CFEqual(window, view.window), view.entries.count > 3
    else { return nil }
    return view
  }
  /// Only what can be pressed or typed in, for a chat whose words are listed separately.
  static func controls(_ view: ViewState) -> String {
    var lines = [String]()
    var left = 2600
    for entry in view.entries where ActionPolicy.buttons.contains(entry.info.role) || ActionPolicy.fields.contains(entry.info.role) {
      let zone = Vault.zone(
        x: (entry.rect.midX - view.frame.minX) / view.frame.width,
        y: (entry.rect.midY - view.frame.minY) / view.frame.height)
      let line = "\(entry.info.id) \(Thinking.title(entry.info.role)) \(entry.info.label.replacingOccurrences(of: "\n", with: " ").prefix(60)) · \(zone)"
      left -= line.count + 1
      guard left > 0 else { break }
      lines.append(line)
    }
    return "ON SCREEN (controls only):\n" + lines.joined(separator: "\n") + "\n"
  }
  static func describe(_ current: Target, _ view: ViewState?) -> String {
    var text = "FRONT: " + current.name
    guard let view else { return text + "\nI can’t read its window. Use look, keys or menus.\n" }
    if let page = view.page, let host = page.host {
      text += " · page " + host + page.path.prefix(80)
    }
    let focus = current.app.element("AXFocusedUIElement")
    text += "\nON SCREEN:\n"
    var seen = Set<String>()
    var controls = [String]()
    var texts = [String]()
    for entry in view.entries {
      let kind = Thinking.title(entry.info.role)
      let zone = Vault.zone(
        x: (entry.rect.midX - view.frame.minX) / view.frame.width,
        y: (entry.rect.midY - view.frame.minY) / view.frame.height)
      let label = entry.info.label.replacingOccurrences(of: "\n", with: " ").prefix(kind == "text" || kind == "row" ? 120 : 70)
      var line = "\(entry.info.id) \(kind) \(label) · \(zone)"
      guard seen.insert(line.drop { $0 != " " }.description).inserted else { continue }
      if kind == "box" {
        if Access.allows(.passwordBoxes), entry.element.protectedField { line += " · password box" }
        if let focus, CFEqual(focus, entry.element) {
          line += " · cursor is here"
          if let length = entry.element.length, length > 1, let cursor = entry.element.value("AXSelectedTextRange", .cfRange, CFRange()), cursor.length == 0 {
            line += cursor.location == 0 ? ", before all of its text" : cursor.location >= length ? ", at the end" : ""
          }
        }
        if let length = entry.element.length { 
          // An empty box in a web page often holds one line break.
          line += length > 1 ? " · has text" : " · empty" }
      }
      if ["checkbox", "tab"].contains(kind), (entry.element.attr("AXValue") as? Int) == 1 { line += " · on" }
      if kind == "text" { texts.append(line) } else { controls.append(line) }
    }
    text += Thinking.fit(controls: controls, texts: texts).map { $0 + "\n" }.joined()
    // What the user is writing, so “make this shorter” has something to work with.
    if let focus, let box = Desktop.pending(in: current), CFEqual(box.field, focus), !Desktop.shell(focus, in: current),
      !Desktop.outsidePage(focus, in: current), box.text.count > 1, !ActionPolicy.hides(box.label)
    {
      let lines = box.text.prefix(3000).components(separatedBy: "\n").map { ActionPolicy.hides($0) ? "[hidden]" : $0 }
      text += "TEXT IN THE BOX with the cursor:\n" + lines.joined(separator: "\n") + (box.text.count > 3000 ? " [cut]" : "") + "\n"
    }
    let more = Thinking.further(view.below)
    return more.isEmpty ? text : text + "FURTHER DOWN THE PAGE:\n" + more + "\n"
  }
}
