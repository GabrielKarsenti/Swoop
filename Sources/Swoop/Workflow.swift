import AppKit
import Policy

@MainActor
extension Session {
  /// `done` holds steps that already ran while the user was still speaking.
  func submit(done: [Intent] = [], spoken: Bool = false) {
    let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !busy, proposal == nil, !text.isEmpty else { return }
    if Rules.isStop(text) {
      stop()
      return
    }
    refresh()
    // A new picture means the request is about it, so the built-in rules don't guess.
    let pictured = attach()
    keep(text)
    records.add(.request, text, app: target?.name ?? "")
    replying = true
    if !pictured { recallImages() }
    if sealed { (sealed, earlier, missed) = (false, nil, nil) }
    showed = (result, answered)
    overheard = false
    result = ""
    answered = false
    lasting = false
    question = text
    Desktop.clear()
    if done.isEmpty { completed = [] }
    expectedWindow = nil
    finding = nil
    endPursuit()
    openBox = false
    notice = ""
    if typist != nil { lostBox = true }
    typist = nil
    expectedPID = target?.pid
    goal = text
    learned = ""
    untold = nil
    sentOnRequest = 0
    didOnRequest = []
    practiced = nil
    worked = nil
    let feedback = done.isEmpty && !pictured ? Feedback.parse(text) : nil
    if feedback == nil { earlier = Earlier(text: text) }
    let id = begin("Working locally…")
    job = Task {
      do {
        try check(id)
        guard text.count <= 4000 else { throw Problem("Use at most 4,000 characters.") }
        var text = text
        if done.isEmpty, let later = Later.parse(text) {
          sequence = [.later(later)]
          try await advance(id)
          return
        }
        if done.isEmpty, Later.cancels(text), !waiting.isEmpty {
          let count = waiting.cancelAll()
          result = count == 1 ? "Cancelled it." : "Cancelled all \(count)."
          end("Cancelled")
          return
        }
        if pictured {
          sequence = [canThink && !live && !share ? .pursue(text) : .question(text)]
          try await advance(id)
          return
        }
        // Teaching a word comes before other lessons: “When I say slew I mean Swoop” isn't a command.
        if done.isEmpty {
          mind.refresh()
          if let spelling = Spelling.parse(text, known: mind.vault.words, isWord: Polisher.isWord) {
            result = try spell(spelling)
            answered = true
            goal = ""
            end("Learned")
            return
          }
        }
        if let feedback, actsOn(feedback, text) {
          sequence = [.pursue(text)]
          try await advance(id)
          return
        }
        if let feedback {
          guard let corrected = try await learn(feedback, id: id) else {
            goal = ""
            end("Learned")
            return
          }
          answered = false
          text = corrected
          goal = corrected
        } else if done.isEmpty {
          let lessons = notebook.lessons
          let taught = lessons.expand(text)
          let expanded = taught != text
          text = taught
          mind.refresh()
          if spoken { text = mind.spelled(text) }
          if !expanded, let known = lessons.similar(text) {
            let core = Lessons.core(text)
            let names = await names()
            if !names(core) {
              text = known.shortcut.command
              if known.practiced { practiced = known.shortcut.said }
            }
          }
        }
        let open = ["open it", "open the folder", "open that", "open the project", "open that project"]
        if mode == .auto, done.isEmpty, let lastProject, open.contains(Rules.normal(text)),
          recent.last?.contains(lastProject) == true
        {
          sequence = [.insight(.project(lastProject, .folder))]
          try await advance(id)
          return
        }
        if mode == .auto, done.isEmpty, !live, !share,
          let insight = Insight.parse(text, in: mind.vault, front: target?.bundle)
        {
          sequence = [.insight(insight)]
          try await advance(id)
          return
        }
        switch mode {
        case .ask: sequence = [.question(text)]
        case .guide: sequence = [.guide(text)]
        case .auto, .steps, .assist:
          if Router.repeats(text), let lastSimple {
            sequence = [.action(lastSimple)]
          } else {
            do {
              sequence = try Ahead.remaining(in: Router.route(text, spoken: spoken), after: done)
            } catch where canThink && error is RoutingError { sequence = [.pursue(text)] }
          }
          if !spoken, sequence == [.question(text)], text.split(separator: " ").count <= 3 {
            // Typing just “Messages” or “GitHub” means opening it.
            let names = await names()
            if names(text) { sequence = [.app(text)] }
          }
          if canThink, !live, !share { sequence = thoughtful(sequence, text) }
          if sequence.count == 1, case .question = sequence.first,
            !text.lowercased().hasPrefix("ask ")
          {
            if mode == .steps { sequence = [.plan(text)] }
            if mode == .assist { sequence = [.press(text)] }
          }
        }
        try await advance(id)
      } catch { fail(error, id) }
    }
  }
  /// Hand questions and open-ended steps to the brain. Plain commands stay instant.
  private func thoughtful(_ steps: [Intent], _ text: String) -> [Intent] {
    var plain = [Intent]()
    for step in steps {
      switch step {
      case .question(let question) where Fact.parse(question).flatMap(Facts.answer) != nil: break
      case .question, .plan, .find, .readWindow, .draft: return plain + [.pursue(text)]
      default: break
      }
      plain.append(step)
    }
    return plain
  }
  /// The built-in rules got stuck, so let the brain take the whole request from here.
  private func escalates(_ error: Error, _ step: Intent) -> Bool {
    if case .insight = step, (error as? Problem)?.gap != true { return false }
    // The request has a password in it, and Claude only gets those when the user turned that on.
    if sealed, !Access.allows(.secrets) { return false }
    return canThink && pursuit == nil && !goal.isEmpty && !live && !share
      && [.auto, .assist, .steps].contains(mode)
      && ((error as? Problem)?.gap == true || error is RoutingError)
  }
  func snapshot(_ target: Target, _ scan: Bool, budget: Double = 3.2) async throws -> ViewState {
    if !target.behind, let expectedPID, expectedPID != target.pid {
      throw Problem("The active app changed. Ask again.")
    }
    for _ in 0..<30 where target.starting { try await Task.sleep(for: .milliseconds(100)) }
    let read = Task.detached(priority: .userInitiated) {
      try ViewState(target, scan: scan, budget: budget)
    }
    let state = try await withTaskCancellationHandler {
      try await read.value
    } onCancel: {
      read.cancel()
    }
    try Task.checkCancellation()
    guard target.valid else { throw Problem("The active app changed. Ask again.") }
    if !target.behind, let expectedWindow, !CFEqual(expectedWindow, state.window) {
      throw Problem("The active window changed. The sequence stopped.")
    }
    return state
  }
  func advance(_ id: UUID) async throws {
    while !sequence.isEmpty {
      try check(id)
      guard completed.count < (pursuit == nil ? Router.limit : 200) || chatting else {
        throw Problem("Stopped after \(completed.count) steps.")
      }
      refresh()
      let current = target
      let next = sequence[0]
      var chasing: String?
      if case .pursue(let text) = next { chasing = text }
      guard chasing != nil || current?.pid == expectedPID else {
        throw Problem("Active app changed. Sequence stopped.")
      }
      sequence.removeFirst()
      let request: Proposal?
      do {
        if let chasing {
          request = try await pursue(chasing, id: id)
        } else {
          request = try await prepare(next, current: current, id: id)
        }
      } catch let error where escalates(error, next) {
        try check(id)
        unlearn()
        sequence = [.pursue(goal)]
        continue
      } catch let error as Problem where chasing != nil && !brain.available && completed.isEmpty {
        // Claude can't be reached. This Mac can still do the basics.
        try check(id)
        endPursuit()
        notice = error.message
        if broughtImages, !about.isEmpty {
          sequence = [.question(chasing ?? "")]
          continue
        }
        sequence = (try? Router.route(chasing ?? "", spoken: true)) ?? [.question(chasing ?? "")]
        continue
      }
      try check(id)
      if chasing == nil, !steering.isEmpty, case .pursue = sequence.first { continue }
      guard let request else { continue }
      if pursuit != nil { sequence = [next] }
      if case .plan = next, completed.count + 1 < Router.limit { sequence.append(next) }
      // With questions turned off, only the user's own “not yet” or “tomorrow” still holds a step.
      let free = Access.allows(.freely) && !Consent.waits(pursuit?.words ?? goal)
      var disposition = request.decision.disposition(autoApprove: free || autoApprove && !request.guess)
      if request.yes != nil, disposition != .blocked {
        // The user asked Swoop to hold this chat, which covers the messages in it.
        disposition = request.agreed && autoApprove ? .run(approved: true) : .review
        if disposition == .review, free || (autoApprove && preapproved(request)) {
          let again = didOnRequest.last.map { $0.deed == request.deed } ?? false
          let before = (sentOnRequest, didOnRequest)
          tally(request)
          Desktop.acted = true
          defer { if !Desktop.acted { (sentOnRequest, didOnRequest) = before } }
          do {
            // The box is read again, so what is shown is what goes.
            try await deliver(
              request.action == .send ? try await letter(id, expecting: nil) : request, brief: again, id: id)
          } catch let error as Problem where pursuit != nil {
            try check(id)
            pursuit?.failed(request.title, error.message)
          }
          continue
        }
      } else if free, disposition == .review {
        disposition = .run(approved: true)
      }
      switch disposition {
      case .blocked: throw Problem("I can’t do that one. You have to do it yourself.")
      case .review:
        proposal = request
        end(
          request.yes.map { "Say “" + $0.words + "” to " + ($0 == .send ? "send this." : "go ahead.") }
            ?? "Review this step within 45 seconds.")
        expiry?.cancel()
        expiry = Task { [weak self] in
          try? await Task.sleep(for: .seconds(45))
          guard let self, !Task.isCancelled, self.proposal?.id == request.id else { return }
          self.closeReply("I waited for your yes, but it didn’t come.", failed: true)
          self.proposal = nil
          self.sequence = []
          self.endPursuit()
          self.failed = true
          self.status = "Review expired. Ask again."
          Desktop.clear()
        }
        return
      case .run(let approved): try await attempt(request, approved: approved, id: id)
      }
    }
    if overheard {
      // Carry on as if nothing was said. An answer being read stays up.
      overheard = false
      (result, answered) = showed
      earlier = nil
      goal = ""
      closeReply("Nothing. It didn’t sound like it was meant for me.")
      end("Ready on this Mac")
      return
    }
    // “Write a prompt that says … and send it”, typed in the bar.
    if pursuit == nil, autoApprove, sentOnRequest == 0, completed.last?.hasPrefix("Type in") == true,
      Consent.read(goal).covers(nil)
    {
      try await arrived()
      let step = try await letter(id, expecting: nil)
      sentOnRequest = 1
      try await deliver(step, id: id)
      try await advance(id)
      return
    }
    if result.isEmpty && !completed.isEmpty { result = completed.joined(separator: " · ") }
    earlier?.outcome = completed.isEmpty ? "Answered" : completed.joined(separator: ", ")
    await improve()
    if !steering.isEmpty, pursuit == nil, canThink, !goal.isEmpty {
      // Something was typed at the very end.
      sequence = [.pursue(goal)]
      try await advance(id)
      return
    }
    if !learned.isEmpty {
      result += (result.isEmpty ? "" : "\n\n") + "Learned. " + learned
      answered = true
      learned = ""
    }
    if !notice.isEmpty {
      result += (result.isEmpty ? "" : "\n\n") + notice
      answered = true
      notice = ""
    }
    if !goal.isEmpty {
      // Private text read on this Mac is never repeated here.
      let outcome = !completed.isEmpty ? completed.joined(separator: ", ") : shareable ? result : "answered"
      recent = Array((recent + [(sealed ? "Something with a password" : goal) + " → " + outcome.prefix(300)]).suffix(4))
    }
    shareable = false
    if sealed { (sealed, earlier, missed) = (false, nil, nil) }
    if share {
      share = false
      singleWindow = nil
    }
    if !completed.isEmpty { recentQA = "" }
    if held, completed.contains(where: { $0.hasPrefix("Type in") }), !result.contains("send it") {
      result += (result.isEmpty ? "" : "\n\n") + "It’s written and waiting for you. Say or type “send it” when it should go."
      answered = true
    }
    expectedWindow = nil
    goal = ""
    end(completed.isEmpty ? "Ready on this Mac" : "Finished · \(completed.count) steps")
    if !completed.isEmpty { portrayLater() }
  }
  /// “… and send it” is already a yes, once for each time they said it, and so are “delete the
  /// note” and “buy it”. Only their own words count, and only for a button that does what they said.
  private func preapproved(_ request: Proposal) -> Bool {
    guard request.yes != nil, !request.guess else { return false }
    let words = pursuit?.words ?? goal
    let consent = Consent.read(words)
    let sends = sentOnRequest < consent.verbs.count
    guard let deed = request.deed else {
      // Return, or a Send button without a name.
      return request.action == .send && consent.covers(nil) && sends
    }
    if [.send, .post, .submit].contains(deed) { return consent.covers(request.label) && sends }
    // “Press enter” in a terminal runs the command.
    if deed == .run, request.action == .send, consent.covers(nil), sends { return true }
    guard Asked.read(words).covers(deed, request.label ?? request.title, done: didOnRequest, dialog: request.dialog, message: request.message) else {
      return false
    }
    // Nobody can say yes to a price they can't see. A table for two has none, a hotel room does.
    if deed == .book, request.price == nil { return !(request.state?.lines ?? []).contains { !Deed.amounts(in: $0).isEmpty } }
    return deed != .pay || request.price != nil
  }
  func tally(_ request: Proposal) {
    if let deed = request.deed, ![.send, .post, .submit].contains(deed) {
      didOnRequest.append(Asked.Done(deed, request.label ?? request.title, dialog: request.dialog))
    } else {
      sentOnRequest += 1
    }
  }
  /// They asked for a draft, or to see it first.
  private var held: Bool { Consent.read(goal).verdict == .hold }
  /// Notice when a rewording works after a miss, and offer to keep it.
  private func improve() async {
    notebook.solved(goal)
    if let (said, did, front, page) = worked, !recording || Router.addressed(said) {
      worked = nil
      let names = await names()
      if let new = Lessons.practice(said, did, front: front, page: page, known: names) {
        notebook.practice(new)
      }
    }
    guard let missed, missed.fresh, !goal.isEmpty, learned.isEmpty else { return }
    let old = Set(Rules.normal(missed.text).split(separator: " "))
    let new = Set(Rules.normal(goal).split(separator: " "))
    let soon = ProcessInfo.processInfo.systemUptime - missed.time < 45
    guard Rules.normal(missed.text) != Rules.normal(goal),
      soon || !old.intersection(new).isEmpty
    else { return }
    let names = await names()
    guard Lessons.teaches(missed.text, goal, known: names) else { return }
    self.missed = nil
    // “Open” in both says nothing. A name in both means it was the same request.
    let shared = Set(Lessons.core(missed.text).split(separator: " "))
      .intersection(Lessons.core(goal).split(separator: " "))
    if soon, !shared.isEmpty,
      (try? notebook.save(shortcut: .init(said: missed.text, command: goal), note: nil)) != nil
    {
      // Said again in other words right after it failed, and now it worked.
      notebook.solved(missed.text)
      learned = "“" + missed.text + "” now does this too. Say “forget that” if it shouldn’t."
      return
    }
    offer = Earlier(text: missed.text, outcome: goal)
    result +=
      (result.isEmpty ? "" : "\n\n") + "Say “learn that” and I’ll do this whenever you say “"
      + missed.text + "”."
  }
  func approve() {
    guard let pending = proposal, !busy else { return }
    expiry?.cancel()
    proposal = nil
    let id = begin("Running approved step…")
    job = Task {
      do {
        try check(id)
        try await attempt(pending, approved: true, id: id)
        try await advance(id)
      } catch { fail(error, id) }
    }
  }
  /// While the brain is working, a step that fails is something to work around.
  func attempt(_ request: Proposal, approved: Bool, id: UUID) async throws {
    do { try await execute(request, approved: approved, id: id) } catch is Detour {
      try check(id)
      pursuit?.failed(request.title, "The user said something new first, so it did not run")
    } catch let error as Problem {
      try check(id)
      guard let pursuit else { throw error }
      pursuit.failed(request.title, error.message)
    }
  }
  private func execute(_ request: Proposal, approved: Bool, id: UUID) async throws {
    try check(id)
    guard !request.expired else { throw Problem("Approval expired. Ask again.") }
    if let state = request.state {
      guard state.target.valid, state.target.behind || (expectedPID == state.target.pid && target?.pid == expectedPID)
      else {
        throw Problem("App changed. Ask again.")
      }
    }
    try await letThemType(id)
    status = request.title + "…"
    if showsSteps {
      // Slow enough to follow.
      if let place = request.spotlight { Sketch.add(.ring(place, request.title)) }
      try await Task.sleep(for: .milliseconds(1100))
      try check(id)
      Desktop.clear()
    }
    switch request.action {
    // Spotlight and typing need the keyboard to be with the app, not the pill.
    case .open, .dictate, .key, .click, .pick, .send, .reveal: onYield?()
    default: break
    }
    var outcome = try await runStep(request, approved)
    try check(id)
    if let said = request.said, let state = request.state {
      switch request.action {
      case .press(let n), .focus(let n):
        if let item = state.entries.first(where: { $0.info.id == n }) {
          layouts.learn(said, item, in: state)
        }
      case .dictate:
        if let box = request.box { layouts.learn(said, box, in: state) }
      default: break
      }
    }
    if case .dictate = request.action, let box = request.box, let state = request.state {
      let typist = Typist(
        state.target, field: state.target.app.element("AXFocusedUIElement") ?? box.element,
        label: box.info.label)
      if request.words.isEmpty {
        // Without the mic there is nobody to type for, so just leave the cursor there.
        if recording || !openBox { self.typist = typist }
      } else {
        openBox = false
        if request.replaces { try await typist.overwrite(request.words) } else { try await typist.type(request.words) }
        guard !typist.waiting else { throw Problem("The text box lost focus. Ask again.") }
        if box.element.protectedField {
          // A password isn't shown, kept for “send it” or repeated to Claude later.
          sealed = true
          records.hideLastRequest()
          outcome = Outcome("Filled in the password box.")
          lastTyped = nil
          pursuit?.pen = nil
        } else {
          outcome = Outcome(typist.summary)
          lastTyped = (state.target.pid, typist.total)
          pursuit?.pen = typist
        }
      }
    }
    if case .dictate = request.action {} else { pursuit?.pen = nil }
    remember(request, outcome)
    trace(request)
    #if LAB
      Lab.sent.append(String(format: "  done %.2f s ", ProcessInfo.processInfo.systemUptime.truncatingRemainder(dividingBy: 1000)) + request.title)
    #endif
    Desktop.clear()
    if let pid = outcome.nextPID {
      expectedPID = pid
      expectedWindow = nil
      if !sequence.isEmpty {
        for _ in 0..<30 {
          try check(id)
          if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { break }
          try await Task.sleep(for: .milliseconds(100))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
          throw Problem("Couldn’t verify the next app. Sequence stopped.")
        }
      }
    } else if request.state?.target.behind != true {
      expectedWindow = pursuit == nil ? request.state?.window : nil
      if case .menu(.newWindow) = request.action { expectedWindow = nil }
    }
    latest = nil
    if pursuit != nil {
      // The next look waits for the screen to settle by itself.
      try await Task.sleep(for: .milliseconds(outcome.nextPID == nil ? 50 : 120))
      try check(id)
      refresh()
    } else if !sequence.isEmpty {
      try await Task.sleep(for: .milliseconds(outcome.nextPID == nil ? 160 : 300))
      try check(id)
      refresh()
      guard target?.pid == expectedPID else {
        throw Problem("The active app changed. Sequence stopped.")
      }
    }
  }
  /// Keep what was done, so it can be done again without thinking.
  private func trace(_ request: Proposal) {
    guard let pursuit, pursuit.trail != nil else { return }
    let did: Lessons.Did
    switch request.action {
    case .open: did = request.app.map { .open($0.name) } ?? .other
    case .browse(let url): did = .go(url)
    case .press(let n):
      let item = request.state?.entries.first { $0.info.id == n }?.info
      did = item.map { ActionPolicy.content($0.role, $0.label) ? .other : .press($0.label) } ?? .other
    case .bookmark(let title): did = .bookmark(title)
    case .key(let key): did = key.care(inField: false, searching: false) == .free ? .key(key) : .other
    default: did = .other
    }
    if did == .other || request.yes != nil { pursuit.trail = nil } else { pursuit.trail?.append(did) }
  }
  func remember(_ request: Proposal, _ outcome: Outcome) {
    // The box keeps showing the chat.
    let shown = chatting ? result : nil
    defer {
      if let shown {
        answered = true
        result = shown
      }
    }
    lastActions.insert(outcome.message, at: 0)
    lastActions = Array(lastActions.prefix(Router.limit))
    completed.append(request.title)
    if let name = request.named, let spot = request.spot, let state = request.state {
      pursuit?.named.append((name, spot, state.frame, state.target.name, state.target.bundle))
    }
    if Rules.simpleActions.contains(request.action) || request.action == .menu(.nextTab)
      || request.action == .menu(.previousTab) || request.action == .menu(.back)
    {
      lastSimple = request.action
    }
    answered = false
    result = completed.count > 1 ? "\(completed.count) steps · " + outcome.message : outcome.message
  }

  private func prepare(_ intent: Intent, current: Target?, id: UUID) async throws -> Proposal? {
    switch intent {
    case .app(let name):
      // Swoop itself is a window here, not an app to look for.
      if let page = Hub.parse("open " + Rules.normal(name)) { return try recall(.hub(page), current: current) }
      let found = await Task.detached {
        let apps = AppInventory.installed()
        let exact = AppChoice.matching(name, in: apps)
        return exact.isEmpty ? AppChoice.matching(Sites.name(name), in: apps) : exact
      }.value
      try check(id)
      guard found.count < 2 else { throw Problem("Multiple matching apps. Open one manually.", gap: canThink) }
      if let app = found.first { return launch(app) }
      if let title = AppInventory.offLimits(name) {
        throw Problem(title + " is off limits for me. Open it yourself.")
      }
      // Memory knows other names for apps and where the projects are.
      if let bundle = mind.vault.note(named: name)?.bundle
        ?? mind.vault.note(named: mind.vault.fix(name))?.bundle,
        let app = await Task.detached(operation: { AppInventory.installed().first { $0.bundle == bundle } }).value
      {
        try check(id)
        return launch(app)
      }
      if let site = Sites.find(name) {
        return try visit(site.url, in: site.browser ?? current?.bundle)
      }
      if let (project, want) = Insight.wanted(name, in: mind.vault) {
        return try recall(.project(project, want), current: current)
      }
      // “a new chat in Claude”: open the app, then look inside it.
      if let part = Router.split(name) {
        let app = await Task.detached {
          AppChoice.matching(part.app, in: AppInventory.installed())
        }.value
        try check(id)
        if app.count == 1 {
          sequence.insert(.within(part.thing), at: 0)
          return app[0].bundle == current?.bundle ? nil : launch(app[0])
        }
      }
      if let current, current.valid, current.eligible, access, Sites.known.contains(current.bundle),
        let view = try? await snapshot(current, false),
        let saved = try? Bookmarks.find(Sites.name(name), in: current.app),
        Rules.normal(saved.title) == Sites.name(name)
      {
        return Proposal(
          action: .bookmark(saved.title), state: view, title: "Open bookmark “" + saved.title + "”",
          menuItem: saved.item, quick: quick)
      }
      if let current, current.valid, current.eligible, access,
        let item = try await inside(name, current: current, id: id)
      {
        return item
      }
      if let project = mind.vault.project(name) {
        return try recall(.project(project.name, .folder), current: current)
      }
      if let current, current.valid, current.eligible, access, !canThink,
        let item = try await spot(name, current: current, id: id)
      {
        return item
      }
      throw Problem(
        "Couldn’t find “" + name + "” as an app, a site I know"
          + (current.map { " or something in " + $0.name } ?? "") + ".", gap: true)
    case .within(let text):
      if let current, current.valid, current.eligible, access,
        let item = try await inside(text, current: current, id: id)
      {
        return item
      }
      if canThink { throw Problem("Couldn’t find “" + text + "”.", gap: true) }
      if let current, current.valid, current.eligible, access,
        let item = try await spot(text, current: current, id: id)
      {
        return item
      }
      guard completed.isEmpty, sequence.isEmpty else {
        throw Problem(
          "Couldn’t find “" + text + "” in " + (current?.name ?? "the front app") + ".", gap: true)
      }
      return try await prepare(.question(text), current: current, id: id)
    case .action(.open(let bundle)):
      let app = try await Task.detached { try AppInventory.resolve(bundle: bundle) }.value
      return launch(app)
    case .action(.browse(let url)):
      // Learned steps begin at their site. When it is already in front, there is nothing to open.
      if practiced != nil, !sequence.isEmpty, let current, Sites.known.contains(current.bundle),
        let window = try? current.window(), ChatReader.host(of: ChatReader.page(in: window)) == url.host
      {
        return nil
      }
      return try visit(url, in: current?.bundle)
    case .bookmark(let name): return try await bookmark(name, current: current, id: id)
    case .find(let text): return try await find(text, current: current, id: id)
    case .draft(let task, let field):
      try await draft(task, field: field, id: id)
      return nil
    case .question(let text) where broughtImages && !about.isEmpty:
      try await describe(text, id: id)
      return nil
    case .question(let text):
      let onScreen = Router.aboutScreen(text)
      if !onScreen, !live, !share {
        if let fact = Fact.parse(text), let known = Facts.answer(fact) {
          answered = true
          result = known
          return nil
        }
        if finds, let place = known(text) { return try look(for: text, at: place) }
      }
      let image = try await contextImage(
        current, look: onScreen && current?.eligible == true)
      let useHistory = image == nil && completed.isEmpty
      try await answer(
        text, id: id, context: useHistory ? recentQA : nil, image: image, current: current)
      // “I don’t have access” isn’t an answer. Go and look instead.
      if image == nil, let reply = Places.settled(result) {
        result = reply
      } else if image == nil {
        guard let place = Places.suggested(result, for: text) else {
          result = ""
          throw Problem(
            "I don’t know which site has that yet. Say “when I ask that, go to” and the site, and I’ll look there from now on.",
            gap: true)
        }
        return try look(for: text, at: place)
      }
      recentQA =
        useHistory
        ? String(("Previous user: " + text + "\nPrevious answer: " + result).suffix(2600)) : ""
      return nil
    case .later(let later):
      completed.append(try waiting.add(later))
      return nil
    case .plan(let text): return try await planned(text, current: current, id: id)
    case .insight(.study(let app)):
      if let app {
        // Go there first, then look.
        sequence = [.app(app), .insight(.study(app: nil))] + sequence
        return nil
      }
      return try await study(current, id: id)
    case .insight(let insight): return try recall(insight, current: current)
    case .backstage(let wish): return try await backstage(wish, id: id)
    default: break
    }
    guard let current, current.valid, current.eligible else {
      throw Problem("Select a supported window first.")
    }
    switch intent {
    case .action(let action):
      let state = try await snapshot(current, false)
      try check(id)
      if case .insert(let text) = action {
        guard !current.web, let selection = try? TextSelection(state, writable: true) else {
          return try await box(nil, words: text, current: current, id: id)
        }
        let words = selection.replacing ? text : Polish.follow(text, after: selection.field.before(1)?.last)
        return try edit(words, in: state, selection: selection)
      }
      if case .menu(let operation) = action {
        return try nativeMenu(operation, in: state)
      }
      return Proposal(action: action, state: state, title: action.summary, quick: quick)
    case .write(let words, let field):
      guard ActionPolicy.clean(words), words.count <= 1200 else {
        throw Problem("Use a single line of up to 1,200 characters.")
      }
      return try await box(field, words: words, current: current, id: id)
    case .guide(let text):
      if share || live {
        try await guide(text, current: current, id: id)
        return nil
      }
      do { return try await match(text, current: current, kind: .guide, id: id) } catch is Problem
      where looks && screen && !canThink {
        try check(id)
        try await guide(text, current: current, id: id)
        return nil
      }
    case .key(let key): return try await pressing(key, said: goal, named: true, in: current)
    case .focus(let text): return try await match(text, current: current, kind: .focus, id: id)
    case .press(let text):
      // A page that was just opened may take a moment to show its buttons.
      let limit = ProcessInfo.processInfo.systemUptime + (practiced == nil || completed.isEmpty ? 0 : 5)
      while true {
        do { return try await match(text, current: current, kind: .press, id: id) } catch let error as Problem
        where error.gap && ProcessInfo.processInfo.systemUptime < limit {
          try await Task.sleep(for: .milliseconds(200))
          try check(id)
        }
      }
    case .readWindow(let text):
      let image = try await contextImage(current, look: true)
      var content = ""
      var state: ViewState?
      if image == nil {
        let view = try await snapshot(current, true)
        state = view
        content = String(
          view.entries.filter { !ActionPolicy.fields.contains($0.info.role) }
            .map { $0.info.label }.joined(separator: "\n").prefix(7000))
        guard !content.isEmpty else { throw Problem("Try Share window once for this app.") }
      }
      try await answer(
        text, id: id, context: image == nil ? "Visible labels and text only:\n" + content : nil,
        image: image, current: current)
      try state?.validate()
      recentQA = ""
      return nil
    case .selected(let task, let replace):
      let state = try await snapshot(current, false)
      try check(id)
      if !replace {
        let text = try state.readSelection()
        if Rules.normal(task).hasPrefix("read ") {
          answered = true
          result = text
        } else {
          try await answer(task, id: id, context: text, image: nil, current: current)
        }
        try state.validate()
        recentQA = ""
        return nil
      }
      let selection = try TextSelection(state, writable: true)
      let text = try selection.read()
      try await answer(
        task + ". Return only the rewritten text, in one line.", id: id,
        context: text, image: nil, current: current, shown: false)
      try selection.validate(state)
      recentQA = ""
      return try edit(result, in: state, selection: selection)
    default: throw Problem("Unsupported command.")
    }
  }
  func visit(_ url: URL, in bundle: String?) throws -> Proposal {
    let browser = try AppInventory.browser(for: url, preferring: bundle)
    var step = Proposal(
      action: .browse(url), state: nil, title: "Open in " + browser.name, app: browser,
      details: url.absoluteString)
    if ActionPolicy.downloads(url) { (step.yes, step.deed) = (.act, .install) }
    return step
  }
  func launch(_ app: AppChoice, explicit: Bool = true) -> Proposal {
    Proposal(
      action: .open(app.bundle), state: nil, title: "Open " + app.name, app: app,
      explicit: explicit, quick: quick, details: app.url.path)
  }
  func edit(_ text: String, in state: ViewState, selection: TextSelection) throws -> Proposal {
    guard ActionPolicy.clean(text), !text.isEmpty, text.count <= 1200 else {
      throw Problem("Use a single line of up to 1,200 characters.")
    }
    let title =
      selection.replacing ? "Replace \(selection.range.length) selected characters" : "Insert text"
    return Proposal(
      action: .insert(text), state: state, title: title, selection: selection,
      details: "Field · " + selection.label + "\n\n" + text)
  }
  func nativeMenu(_ command: MenuOperation, in state: ViewState, explicit: Bool = true) throws
    -> Proposal
  {
    let item = try state.menuItem(command)
    return Proposal(
      action: .menu(command), state: state, title: command.rawValue, menuItem: item,
      explicit: explicit, details: "Menu item · " + item.text("AXTitle"))
  }
  func answer(
    _ text: String, id: UUID, context: String?, image: ScreenImage?, current: Target?,
    shown: Bool = true
  ) async throws
  {
    try check(id)
    status = "Answering on this Mac…"
    let shared = live || share
    let answer = try await think(
      Request(op: "ask", text: text, context: context, ocr: image?.ocr, image: image?.png))
    try check(id)
    // An answer about one picture stays true after the window moves.
    if shared, let current, let image { try image.validate(current) }
    answered = shown
    result = answer.text ?? ""
  }
}
