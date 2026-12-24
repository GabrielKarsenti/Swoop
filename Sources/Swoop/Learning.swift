import AppKit
import Policy

/// The Markdown note that holds what Swoop has learned. Point `learningNote` at an
/// Obsidian vault to keep it there. Other apps may edit the note at any time.
struct Notebook {
  let url: URL
  init(_ preferences: UserDefaults) {
    url =
      preferences.string(forKey: "learningNote").map {
        URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)
      } ?? Worker.root.appendingPathComponent("Swoop Learned.md")
  }
  private func read() throws -> String {
    guard FileManager.default.fileExists(atPath: url.path) else { return Lessons.template }
    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard size < 400_000 else { throw Problem("The Swoop Learned note is too long to read.") }
    return try String(contentsOf: url, encoding: .utf8)
  }
  /// An unreadable note never blocks a request. Saving to it reports the problem.
  var lessons: Lessons { (try? read()).map(Lessons.init(markdown:)) ?? Lessons() }
  private func write(_ text: String) throws {
    do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
      throw Problem("Couldn’t save to “" + url.lastPathComponent + "”. Nothing was learned.")
    }
  }
  func save(shortcut: Lessons.Shortcut?, note: String?) throws {
    let current: String
    do { current = try read() } catch {
      throw Problem("Couldn’t read “" + url.lastPathComponent + "”. Nothing was learned.")
    }
    try write(Lessons.add(shortcut: shortcut, note: note, to: current, at: Date()))
  }
  /// Remember the page that answered a question.
  func found(_ question: String, at url: URL) throws {
    guard question.count <= 160, Lessons.savable(question), Lessons.asks(question) else { return }
    try write(Lessons.add(route: .init(question: question, url: url), to: try read(), at: Date()))
  }
  /// Keep a request that didn't work, so it can be fixed later.
  func missed(_ text: String, _ reason: String) {
    let reason = String(reason.prefix(140))
    guard text.count <= 160, Lessons.savable(text), Lessons.savable(reason),
      let note = try? read()
    else { return }
    try? write(Lessons.add(miss: text, reason: reason, to: note, at: Date()))
  }
  func solved(_ text: String) {
    guard let note = try? read(), Lessons(markdown: note).missed(text) else { return }
    try? write(Lessons.solve(text, in: note))
  }
  /// Steps that worked, kept without being asked.
  func practice(_ shortcut: Lessons.Shortcut) {
    guard let note = try? read() else { return }
    try? write(Lessons.add(practiced: shortcut, to: note, at: Date()))
  }
  func drop(_ said: String) {
    guard let note = try? read() else { return }
    let text = Lessons.drop(said, from: note)
    if text != note { try? write(text) }
  }
  func forget() throws -> [String] {
    let (text, removed) = Lessons.forget(in: try read())
    if !removed.isEmpty { try write(text) }
    return removed
  }
  @MainActor func open() {
    if !FileManager.default.fileExists(atPath: url.path) { try? write(Lessons.template) }
    Mind.show(url)
  }
}

/// The last request, kept in memory for ten minutes so it can still be corrected
/// after the pill closes.
struct Earlier {
  let text: String
  var outcome = ""
  var time = ProcessInfo.processInfo.systemUptime
  var fresh: Bool { ProcessInfo.processInfo.systemUptime - time < 600 }
}

@MainActor
extension Session {
  /// Every model request carries the user's lessons.
  func think(_ request: Request) async throws -> Reply {
    var request = request
    request.lessons = notebook.lessons.context
    return try await model.call(request)
  }

  /// Tells whether a name is an app, a site or something in memory.
  func names() async -> @Sendable (String) -> Bool {
    let apps = await Task.detached { AppInventory.installed() }.value
    let vault = mind.vault
    return { name in
      !AppChoice.matching(name, in: apps).isEmpty
        || !AppChoice.matching(Sites.name(name), in: apps).isEmpty || Sites.find(name) != nil
        || vault.note(named: name)?.bundle != nil || vault.project(name) != nil
    }
  }

  /// The steps it learned by itself didn't fit this time, so work it out again.
  func unlearn() {
    guard let practiced else { return }
    notebook.drop(practiced)
    self.practiced = nil
  }

  /// “No, that's not how I sign off” is worth doing now, not only writing down. The brain fixes
  /// it and saves what should last. If it doesn't, `untold` is saved word for word.
  func actsOn(_ feedback: Feedback, _ text: String) -> Bool {
    guard case .note(let words, last: true) = feedback, mode == .auto, canThink, !live, !share, !Feedback.praises(words)
    else { return false }
    if let last = earlier, last.fresh {
      if Feedback.unhappy(text) { notebook.drop(last.text) }
      if Feedback.lasting(words), Lessons.savable(words), words.count <= 300 {
        untold = (Lessons.savable(last.text) && !last.text.isEmpty ? "About “" + last.text.prefix(120) + "”: " : "") + words
      }
    }
    return true
  }
  /// Save feedback. Returns the corrected command to run now, if there is one.
  func learn(_ feedback: Feedback, id: UUID) async throws -> String? {
    let last = earlier?.fresh == true ? earlier : nil
    func pair(_ said: String, _ command: String) -> String {
      "When you say “" + said + "”, I’ll do “" + command + "”."
    }
    answered = true
    if let last, Feedback.unhappy(prompt) || { if case .correction = feedback { true } else { false } }() {
      // Whatever it did for that wasn't right, so it shouldn't do the same again.
      notebook.drop(last.text)
    }
    switch feedback {
    case .recall: result = notebook.lessons.summary
    case .forget:
      let removed = try notebook.forget()
      result =
        removed.isEmpty
        ? "There’s nothing recent to forget." : "Forgot: " + removed.joined(separator: "\n")
    case .keep:
      guard let offer, offer.fresh else {
        result = "Tell me what to learn: “when I say …, open …”."
        break
      }
      try notebook.save(
        shortcut: .init(said: offer.text, command: offer.outcome), note: nil)
      notebook.solved(offer.text)
      result = "Learned. " + pair(offer.text, offer.outcome)
      self.offer = nil
    case .shortcut(let said, let command):
      // “When I ask that, go to …” refers to the last question.
      let asked = ["that", "this", "it"].contains(Rules.normal(said)) ? last?.text ?? said : said
      if let route = Lessons.route(asked, command) {
        try notebook.found(route.question, at: route.url)
        result = "Learned. For “" + asked + "” I’ll look in " + (route.url.host ?? "there") + "."
        break
      }
      if let reason = Lessons.allowed(said, command) { throw Problem(reason) }
      let names = await names()
      for case .app(let name) in (try? Router.route(command, spoken: true)) ?? []
      where !names(name) {
        throw Problem("I couldn’t find “" + name + "”, so I didn’t save that. Say it once more.")
      }
      try notebook.save(shortcut: .init(said: said, command: command), note: nil)
      result = "Learned. " + pair(said, command)
    case .correction(let raw):
      let command = mind.vault.fix(raw)
      let names = await names()
      // A mishearing is fixed by doing the right thing now, not by a shortcut.
      if let last, Lessons.teaches(last.text, command, known: names) {
        try notebook.save(shortcut: .init(said: last.text, command: command), note: nil)
        learned = pair(last.text, command)
      }
      return command
    case .note(let text, let aboutLast):
      guard Lessons.savable(text), text.count <= 300 else {
        throw Problem("I don’t save passwords, codes or long numbers. Keep it under 300 characters.")
      }
      let subject = aboutLast ? last : nil
      var shortcut: Lessons.Shortcut?
      if let subject {
        status = "Learning from that…"
        let reply = try? await model.call(
          Request(
            op: "learn", text: text,
            context: "Last command: " + subject.text + "\nWhat happened: " + subject.outcome))
        try check(id)
        if let command = reply?.text.map(Feedback.trimmed), command.uppercased() != "NONE",
          Lessons.allowed(subject.text, command) == nil
        {
          shortcut = .init(said: subject.text, command: command)
        }
      }
      let about =
        subject.flatMap { Lessons.savable($0.text) ? "About “" + $0.text.prefix(120) + "”: " : nil }
        ?? ""
      try notebook.save(shortcut: shortcut, note: about + text)
      result =
        shortcut.map {
          "Learned. " + pair($0.said, $0.command) + " Say “forget that” if that’s wrong."
        } ?? "Saved. I’ll keep that in mind."
    }
    return nil
  }

  /// Look at the front window when words alone found nothing. The result is a guess,
  /// so it is highlighted and waits for approval even when auto-approve is on.
  func spot(_ text: String, current: Target, id: UUID) async throws -> Proposal? {
    guard !ActionPolicy.sensitive(text), ActionPolicy.allowsApp(current.bundle, name: text),
      let image = try? await contextImage(current, fresh: true, look: true)
    else { return nil }
    try check(id)
    status = "Looking at " + current.name + "…"
    let reply = try await think(Request(op: "point", text: text, ocr: image.ocr, image: image.png))
    try check(id)
    guard let point = reply.point, point.count == 2,
      point.allSatisfy({ (0...1000).contains($0) })
    else { return nil }
    let place = CGPoint(
      x: image.rect.minX + image.rect.width * CGFloat(point[0]) / 1000,
      y: image.rect.minY + image.rect.height * CGFloat(point[1]) / 1000)
    let view = try await snapshot(current, true)
    try check(id)
    let item = view.entries.filter {
      (ActionPolicy.buttons.contains($0.info.role) || ActionPolicy.fields.contains($0.info.role))
        && $0.rect.insetBy(dx: -6, dy: -6).contains(place)
    }.min { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
    guard let item, var proposal = try? control(item, in: view, explicit: false) else { return nil }
    Desktop.highlight(item.rect)
    proposal.guess = true
    return proposal
  }
}
