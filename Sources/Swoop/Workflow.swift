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
    result = ""
    answered = false
    Desktop.clear()
    if done.isEmpty { completed = [] }
    expectedWindow = nil
    finding = nil
    if typist != nil { lostBox = true }
    typist = nil
    expectedPID = target?.pid
    goal = text
    learned = ""
    let feedback = done.isEmpty ? Feedback.parse(text) : nil
    if feedback == nil { earlier = Earlier(text: text) }
    let id = begin("Working locally…")
    job = Task {
      do {
        try check(id)
        guard text.count <= 4000 else { throw Problem("Use at most 4,000 characters.") }
        var text = text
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
          text = notebook.lessons.expand(text)
        }
        switch mode {
        case .ask: sequence = [.question(text)]
        case .guide: sequence = [.guide(text)]
        case .auto, .steps, .assist:
          if Router.repeats(text), let lastSimple {
            sequence = [.action(lastSimple)]
          } else {
            sequence = try Ahead.remaining(in: Router.route(text, spoken: spoken), after: done)
          }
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
  func snapshot(_ target: Target, _ scan: Bool) async throws -> ViewState {
    if let expectedPID, expectedPID != target.pid {
      throw Problem("The active app changed. Ask again.")
    }
    let read = Task.detached(priority: .userInitiated) { try ViewState(target, scan: scan) }
    let state = try await withTaskCancellationHandler {
      try await read.value
    } onCancel: {
      read.cancel()
    }
    try Task.checkCancellation()
    guard target.valid else { throw Problem("The active app changed. Ask again.") }
    if let expectedWindow, !CFEqual(expectedWindow, state.window) {
      throw Problem("The active window changed. The sequence stopped.")
    }
    return state
  }
  func advance(_ id: UUID) async throws {
    while !sequence.isEmpty {
      try check(id)
      guard completed.count < Router.limit else { throw Problem("Stopped at 12 steps.") }
      refresh()
      let current = target
      guard current?.pid == expectedPID else {
        throw Problem("Active app changed. Sequence stopped.")
      }
      let next = sequence.removeFirst()
      let request = try await prepare(next, current: current, id: id)
      try check(id)
      guard let request else { continue }
      if case .plan = next, completed.count + 1 < Router.limit { sequence.append(next) }
      switch request.decision.disposition(autoApprove: autoApprove && !request.guess) {
      case .blocked: throw Problem("That action requires you to do it manually.")
      case .review:
        proposal = request
        end("Review this step within 45 seconds.")
        expiry?.cancel()
        expiry = Task { [weak self] in
          try? await Task.sleep(for: .seconds(45))
          guard let self, !Task.isCancelled, self.proposal?.id == request.id else { return }
          self.proposal = nil
          self.sequence = []
          self.failed = true
          self.status = "Review expired. Ask again."
          Desktop.clear()
        }
        return
      case .run(let approved): try await execute(request, approved: approved, id: id)
      }
    }
    if result.isEmpty && !completed.isEmpty { result = completed.joined(separator: " · ") }
    earlier?.outcome = completed.isEmpty ? "Answered" : completed.joined(separator: ", ")
    improve()
    if !learned.isEmpty {
      result += (result.isEmpty ? "" : "\n\n") + "Learned. " + learned
      answered = true
      learned = ""
    }
    if share {
      share = false
      singleWindow = nil
    }
    if !completed.isEmpty { recentQA = "" }
    expectedWindow = nil
    goal = ""
    end(completed.isEmpty ? "Ready on this Mac" : "Finished · \(completed.count) steps")
  }
  /// Notice when a rewording works after a miss, and offer to keep it.
  private func improve() {
    notebook.solved(goal)
    guard let missed, missed.fresh, !goal.isEmpty, learned.isEmpty else { return }
    let old = Set(Rules.normal(missed.text).split(separator: " "))
    let new = Set(Rules.normal(goal).split(separator: " "))
    let soon = ProcessInfo.processInfo.systemUptime - missed.time < 45
    guard Rules.normal(missed.text) != Rules.normal(goal),
      soon || !old.intersection(new).isEmpty, Lessons.allowed(missed.text, goal) == nil
    else { return }
    offer = Earlier(text: missed.text, outcome: goal)
    self.missed = nil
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
        try await execute(pending, approved: true, id: id)
        try await advance(id)
      } catch { fail(error, id) }
    }
  }
  private func execute(_ request: Proposal, approved: Bool, id: UUID) async throws {
    try check(id)
    guard !request.expired else { throw Problem("Approval expired. Ask again.") }
    if let state = request.state {
      guard expectedPID == state.target.pid, target?.pid == expectedPID, state.target.valid else {
        throw Problem("App changed. Ask again.")
      }
    }
    status = request.title + "…"
    switch request.action {
    // Spotlight and typing need the keyboard to be with the app, not the pill.
    case .open, .dictate: onYield?()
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
        self.typist = typist
      } else {
        try await typist.type(request.words)
        guard !typist.waiting else { throw Problem("The text box lost focus. Ask again.") }
        outcome = Outcome(typist.summary)
      }
    }
    remember(request, outcome)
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
    } else {
      expectedWindow = request.state?.window
      if case .menu(.newWindow) = request.action { expectedWindow = nil }
    }
    latest = nil
    if !sequence.isEmpty {
      try await Task.sleep(for: .milliseconds(outcome.nextPID == nil ? 240 : 450))
      try check(id)
      refresh()
      guard target?.pid == expectedPID else {
        throw Problem("The active app changed. Sequence stopped.")
      }
    }
  }
  func remember(_ request: Proposal, _ outcome: Outcome) {
    lastActions.insert(outcome.message, at: 0)
    lastActions = Array(lastActions.prefix(Router.limit))
    completed.append(request.title)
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
      let found = await Task.detached {
        let apps = AppInventory.installed()
        let exact = AppChoice.matching(name, in: apps)
        return exact.isEmpty ? AppChoice.matching(Sites.name(name), in: apps) : exact
      }.value
      try check(id)
      guard found.count < 2 else { throw Problem("Multiple matching apps. Open one manually.") }
      if let app = found.first { return launch(app) }
      if let site = Sites.find(name) {
        return try visit(site.url, in: site.browser ?? current?.bundle)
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
      if let current, current.valid, current.eligible, access,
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
      return try visit(url, in: current?.bundle)
    case .bookmark(let name): return try await bookmark(name, current: current, id: id)
    case .find(let text): return try await find(text, current: current, id: id)
    case .draft(let task, let field):
      try await draft(task, field: field, id: id)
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
    case .plan(let text): return try await planned(text, current: current, id: id)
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
        return try edit(text, in: state, selection: selection)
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
      where looks && screen {
        try check(id)
        try await guide(text, current: current, id: id)
        return nil
      }
    case .focus(let text): return try await match(text, current: current, kind: .focus, id: id)
    case .press(let text): return try await match(text, current: current, kind: .press, id: id)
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
    return Proposal(
      action: .browse(url), state: nil, title: "Open in " + browser.name, app: browser,
      details: url.absoluteString)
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
