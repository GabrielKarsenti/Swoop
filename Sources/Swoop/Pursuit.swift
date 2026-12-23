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
  private(set) var plan: Plan?
  private var queue = [Move]()
  private var taken = 0
  private var arrived: CheckedContinuation<Void, Never>?
  private(set) var replying = false
  private(set) var problem: Error?
  init(_ said: String) { self.said = said }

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
      self.pursuit = pursuit
      if yields { driver.start() }
    }
    while true {
      try await yieldToUser(pursuit, id: id)
      if !steering.isEmpty {
        pursuit.changes += steering
        steering = []
        pursuit.outdated()
      }
      refresh()
      if pursuit.turns > 0, pursuit.left > 0 || pursuit.replying, target?.pid != expectedPID {
        pursuit.log.append((target?.name ?? "Another app") + " is in front now")
        pursuit.troubled = true
        pursuit.outdated()
      }
      if pursuit.stale { try await pursuit.settle() }
      try check(id)
      if !pursuit.replying, pursuit.left == 0 {
        if let plan = pursuit.plan, pursuit.changes.isEmpty, !pursuit.troubled, !plan.more {
          return try conclude(pursuit, plan)
        }
        try await consult(pursuit, id: id)
      }
      guard let move = try await pursuit.next() else { continue }
      try check(id)
      refresh()
      do {
        if let step = try await prepare(move, pursuit, id: id) {
          pursuit.log.append("did: " + step.title)
          return step
        }
      } catch let error as Problem {
        pursuit.failed(step(move), error.message)
      }
      try check(id)
      if self.pursuit == nil { return nil }
    }
  }
  private func step(_ move: Move) -> String {
    switch move {
    case .press(let n): return "press \(n)"
    case .type(_, let n): return "type " + (n.map(String.init) ?? "here")
    case .key(let key): return "key " + key.title
    case .open(let name): return "open " + name
    case .go(let url): return "go " + (url.host ?? "")
    case .menu(let path): return "menu " + path.joined(separator: " > ")
    default: return "that step"
    }
  }
  private func conclude(_ pursuit: Pursuit, _ plan: Plan) throws -> Proposal? {
    if !plan.say.isEmpty {
      result = plan.say
      answered = true
      shareable = true
    } else if completed.isEmpty, recording, plan.unknown.isEmpty {
      // The mic picked up something that wasn't meant for Swoop.
      overheard = true
    } else if completed.isEmpty {
      throw Problem("I’m not sure what to do with that. Say it another way.", gap: true)
    }
    if pursuit.read, answered, let url = pursuit.visited.flatMap(Lessons.page), finds,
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
    pursuit = nil
    steering = []
    driver.stop()
    brain.fresh()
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
    guard pursuit.turns < 24 else { throw Problem("That’s taking too many steps. Try a smaller piece.") }
    pursuit.turns += 1
    refresh()
    status = pursuit.turns == 1 ? "Thinking…" : "Looking…"
    var scene: Scene?
    if let current = target, current.eligible, current.valid, access {
      expectedPID = current.pid
      expectedWindow = nil
      // Something was just opened or pressed, so give it a moment to finish drawing.
      scene = await look(current, settle: pursuit.turns > 1 || !completed.isEmpty, id: id)
    }
    try check(id)
    self.scene = scene
    var picture: Data?
    let blind = scene?.view == nil || (scene?.view?.entries.count ?? 0) < 6
    if pursuit.wantsPicture || (blind && pursuit.turns > 1), let current = target,
      let image = try? await contextImage(current, fresh: true, look: true)
    {
      picture = image.jpeg
      self.scene?.picture = image.rect
    }
    try check(id)
    let wanted = pursuit.wantsPicture
    pursuit.wantsPicture = false
    if let page = scene?.view?.page { pursuit.visited = page }
    if pursuit.turns > 1 { pursuit.read = true }

    var text = ""
    if pursuit.turns == 1 {
      text += "SAID: " + pursuit.said + "\n"
      if !recent.isEmpty { text += "EARLIER:\n" + recent.map { "- " + $0 }.joined(separator: "\n") + "\n" }
      let facts = mind.vault.brief(for: pursuit.said, app: target.flatMap { mind.vault.note(bundle: $0.bundle)?.name })
      if !facts.isEmpty { text += "MEMORY:\n" + facts + "\n" }
      if let lessons = notebook.lessons.context { text += "LESSONS:\n" + lessons.map { "- " + $0 }.joined(separator: "\n") + "\n" }
      if let url = notebook.lessons.route(for: pursuit.said) {
        text += "This was answered before at " + url.absoluteString + "\n"
      }
      text += Facts.today + "\n"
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
    if wanted, picture == nil { text += "No picture is available.\n" }
    text += scene?.description ?? "FRONT: " + (target.map { $0.name + ". I can’t read or control this app." } ?? "nothing")
    pursuit.log = []
    pursuit.changes = []
    pursuit.expect()
    let request = text
    let image = picture
    #if LAB
      Lab.sent.append("> " + request + (image == nil ? "" : "\n[picture]"))
      let asked = ProcessInfo.processInfo.systemUptime
    #endif
    Task {
      do {
        let reply = try await brain.ask(request, image: image) { partial in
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

  /// Turn one move into a checked step. Small ones run here and return nil.
  private func prepare(_ move: Move, _ pursuit: Pursuit, id: UUID) async throws -> Proposal? {
    let said = ([pursuit.said] + pursuit.changes).joined(separator: " ")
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
    case .wait:
      status = "Waiting…"
      try await Task.sleep(for: .milliseconds(700))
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
    case .open(let name):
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
      if let real = Desktop.control(at: point, in: current), !real.label.isEmpty {
        label = real.label
        if ActionPolicy.care(label: name).rawValue > ActionPolicy.care(label: real.label).rawValue { label = name }
      }
      Desktop.highlight(CGRect(x: point.x - 18, y: point.y - 16, width: 36, height: 32))
      return Proposal(
        action: .click(label), state: view, title: "Click “" + label + "”",
        explicit: Rules.related(said, label), quick: quick, details: "Found by looking", spot: point)
    case .type(let text, let n):
      let current = try front()
      let words = Session.lines(text)
      guard ActionPolicy.clean(words.replacingOccurrences(of: "\n", with: " ")), words.count <= 4000 else { throw Problem("I can’t type that text.") }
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
    case .key(let key):
      let current = try front()
      let view = try await snapshot(current, false)
      let field = Desktop.pending(in: current)
      let care = key.care(inField: field != nil, searching: field.map { Desktop.searching($0.field) } ?? false)
      var step = Proposal(action: .key(key), state: view, title: "Press " + key.title, quick: quick)
      switch care {
      case .free: break
      case .asked(let words):
        guard !Set(Rules.normal(said).split(separator: " ").map(String.init)).isDisjoint(with: words) else {
          throw Problem("The user didn’t ask for " + key.title + ".")
        }
      case .send:
        try mayStillSend(said)
        step = sending(in: current, view: view, field: field, key: key)
      case .delete:
        step.yes = .delete
        step.details = "Deletes what is selected in " + current.name
      case .never: throw Problem(key.title + " is off limits.")
      }
      return step
    case .menu(let path):
      let current = try front()
      let view = try await snapshot(current, false)
      let found = try Desktop.menu(path, in: current)
      var step = Proposal(
        action: .pick(path), state: view, title: "Choose " + path.joined(separator: " › "),
        menuItem: found, explicit: Rules.related(said, path.last ?? ""), quick: quick,
        details: "Menu item")
      if step.decision == .confirm { step.yes = ActionPolicy.deletes(path.last ?? "") ? .delete : .send }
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
        step.yes = .send
        step.details = Desktop.pending(in: current)?.text ?? found.info.label
        return step
      }
      let view = try await snapshot(current, false)
      let field = Desktop.pending(in: current)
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
        step.yes = .delete
        return step
      }
      let view = try await snapshot(current, false)
      guard Desktop.pending(in: current) == nil else { throw Problem("The cursor is in a text box, so Delete would only erase a letter.") }
      var step = Proposal(
        action: .key(Key("delete")!), state: view, title: "Delete", quick: quick,
        details: "Deletes what is selected in " + current.name)
      step.yes = .delete
      return step
    }
  }
  private func typing(_ words: String, in found: Found, _ view: ViewState, _ current: Target) -> Proposal {
    Proposal(
      action: .dictate, state: view, title: "Type in " + current.name, quick: quick,
      details: "Box · " + found.info.label + (words.isEmpty ? "" : "\n\n" + words), box: found, words: words)
  }
  /// Press a listed item. Rows and text are clicked, since many apps give them no press action.
  func step(on found: Found, in view: ViewState, said: String) throws -> Proposal {
    let role = found.info.role
    let named = Rules.related(said, found.info.label) || ActionPolicy.routine(found.info.label)
    if ActionPolicy.fields.contains(role) || (ActionPolicy.buttons.contains(role) && found.element.pressable) {
      var step = try control(found, in: view, explicit: named, said: found.info.label)
      switch step.decision {
      case .confirm: step.yes = ActionPolicy.deletes(found.info.label) ? .delete : .send
      case .blocked:
        // Sends and deletes always stop for the user's own yes, so they may be proposed.
        if ActionPolicy.care(found.info, in: view.target.bundle) == .confirm {
          step = try control(found, in: view, explicit: true, said: nil)
          step.yes = ActionPolicy.deletes(found.info.label) ? .delete : .send
        } else {
          throw Problem("“" + found.info.label + "” is something the user has to press or ask for by name.")
        }
      default: break
      }
      if step.yes == .send { step.details = Desktop.pending(in: view.target)?.text ?? found.info.label }
      return step
    }
    let point = CGPoint(x: found.rect.midX, y: found.rect.midY)
    guard view.frame.contains(point) else { throw Problem("That item is out of view. Scroll first.") }
    Desktop.highlight(found.rect)
    return Proposal(
      action: .click(found.info.label), state: view, title: "Click “" + found.info.label + "”",
      explicit: true, quick: quick, details: Thinking.title(role), spot: point)
  }
  /// A step that sends what is in the box, once the user says “send it”.
  private func mayStillSend(_ said: String) throws {
    if Dictation.holds(said) { throw Problem("The user said not to send it. Leave it as a draft.") }
  }
  func sending(
    in current: Target, view: ViewState, field: (field: AXUIElement, label: String, text: String)?, key: Key
  ) -> Proposal {
    Proposal(
      action: .send, state: view, title: "Send in " + current.name, quick: quick,
      details: field.map { $0.text.isEmpty ? "The box is empty" : $0.text } ?? "Return in " + current.name,
      yes: .send, key: key)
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
    if settle { try? await Task.sleep(for: .milliseconds(current.web ? 250 : 120)) }
    while true {
      guard run == id, !Task.isCancelled else { break }
      if let view = try? await snapshot(current, true, budget: settle ? 3.2 : 1.4) {
        last = view
        #if LAB
          scans += 1
        #endif
        // Clocks, badges and ads keep changing on a busy page, so nearly the same is enough.
        let steady = abs(view.entries.count - count) <= view.entries.count / 25
        if !settle || (steady && count > 3 && view.loaded) { break }
        count = view.entries.count
      }
      guard ProcessInfo.processInfo.systemUptime < limit else { break }
      try? await Task.sleep(for: .milliseconds(180))
    }
    if !settle, current.web, last.map({ $0.page == nil || !$0.loaded }) != false, run == id, !Task.isCancelled {
      // The page isn't readable yet, so take the longer look.
      return await look(current, settle: true, id: id)
    }
    if let last { absorb(last) }
    return Scene(view: last, picture: nil, description: Self.describe(current, last))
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
        if let focus, CFEqual(focus, entry.element) { line += " · cursor is here" }
        if let length = entry.element.length { 
          // An empty box in a web page often holds one line break.
          line += length > 1 ? " · has text" : " · empty" }
      }
      if ["checkbox", "tab"].contains(kind), (entry.element.attr("AXValue") as? Int) == 1 { line += " · on" }
      if kind == "text" { texts.append(line) } else { controls.append(line) }
    }
    text += Thinking.fit(controls: controls, texts: texts).map { $0 + "\n" }.joined()
    let more = Thinking.further(view.below)
    return more.isEmpty ? text : text + "FURTHER DOWN THE PAGE:\n" + more + "\n"
  }
}
