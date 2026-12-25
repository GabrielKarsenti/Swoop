import AVFoundation
import AppKit
import Policy

/// Always-on listening. The microphone stays open across requests until the user turns it
/// off, and work is done in order beside it, so talking and acting overlap.
@MainActor
extension Session {
  /// Keep the mic on after a request. Off means one request per press.
  var continuous: Bool {
    get { !preferences.bool(forKey: "oneRequestPerPress") }
    set { preferences.set(!newValue, forKey: "oneRequestPerPress") }
  }
  /// Open apps through Spotlight, falling back to opening them directly.
  var spotlight: Bool {
    get { !preferences.bool(forKey: "neverSpotlight") }
    set { preferences.set(!newValue, forKey: "neverSpotlight") }
  }
  private var eagerness: Ear.Eager {
    guard streaming, [.auto, .assist, .steps].contains(mode) else { return .none }
    return autoApprove ? .opens : quick ? .simple : .none
  }

  /// `keeping` leaves the mic on for one request after another, whatever the setting says.
  /// With `far`, a phone does the listening and this Mac's microphone stays off.
  func listen(keeping: Bool = false, far: Bool = false) {
    guard !recording else { return }
    // Turning the mic on in the middle of something leaves that alone.
    let working = busy || proposal != nil
    refresh()
    guard mic || far else {
      failed = true
      status = "Allow Microphone access"
      requestMic()
      return
    }
    do {
      let stream = far ? microphone.far() : try microphone.start()
      let token = UUID()
      utterance = token
      recording = true
      heard = ""
      if !working {
        failed = false
        answered = false
        prompt = ""
        result = ""
        completed = []
        sequence = []
        status = "Listening…"
      }
      cacheExpiry?.cancel()
      player?.stop()
      speaking = false
      let once = !continuous && !keeping
      keeps = keeping
      hearing = Task { await follow(stream, token, once: once, far: far) }
      if once {
        Task {
          try? await Task.sleep(for: .seconds(30))
          if self.utterance == token, self.recording { self.release() }
        }
      }
      onYield?()
    } catch {
      microphone.stop()
      failed = true
      status = error.localizedDescription
    }
  }

  #if LAB
    /// Listen to a recording instead of the microphone.
    func hear(_ stream: AsyncStream<Microphone.Chunk>) {
      let token = UUID()
      utterance = token
      recording = true
      hearing = Task { await follow(stream, token, once: false) }
      onYield?()
    }
  #endif

  /// Turn the mic off. Words already spoken still finish.
  func release() {
    guard recording else { return }
    microphone.stop()
    recording = false
    if !busy, typist == nil, !failed, result.isEmpty { status = "Finishing…" }
  }

  /// Words for a text box still go there when something else begins.
  func finishTyping() {
    guard typist != nil else { return }
    if draft.isEmpty { typist = nil } else { take([.doneTyping]) }
  }
  /// Turn the mic off without acting on the sentence that is still being said. It is handed back,
  /// so the person can finish it by typing.
  func quiet() -> String {
    guard recording else { return "" }
    let words = typist == nil ? heard : ""
    finishTyping()
    utterance = UUID()
    microphone.stop()
    recording = false
    heard = ""
    if !busy, !failed { status = "Ready on this Mac" }
    return words
  }

  private func follow(_ stream: AsyncStream<Microphone.Chunk>, _ token: UUID, once: Bool, far: Bool = false) async {
    let installed = await Task.detached { AppInventory.installed().map(\.name) }.value
    let apps = Set(installed.map(Rules.normal))
    mind.apps = installed
    let vault = mind.vault
    var ear = Ear(eager: eagerness) { name in
      // “Open Swoop” may still become “open Swoop settings”.
      Rules.normal(name) != "swoop" && (apps.contains(Rules.normal(name)) || apps.contains("google " + Rules.normal(name))
        || Sites.find(name) != nil || vault.note(named: name)?.bundle != nil)
    }
    var seconds = 0.0
    var said = false
    let near = NearVoice(microphone, preferences, known: known)
    var rate = 48000.0
    var judged = ""
    var whole = false
    do {
      _ = try await voice.call(Request(op: "begin", names: mind.expected, who: known.isOn && !far))
      for await chunk in stream {
        guard utterance == token else { break }
        seconds += Double(chunk.data.count / 4) / chunk.rate
        rate = chunk.rate
        // Nothing while nobody talks, so an open mic costs almost nothing.
        let pieces = near.hear(chunk, talking: !heard.isEmpty)
        guard let newest = pieces.last else { continue }
        for early in pieces.dropLast() {
          _ = try await voice.call(Request(op: "chunk", samples: early.data, rate: early.rate))
        }
        if heard != judged {
          judged = heard
          // While typing into a box, a short pause isn't the end of anything.
          whole = !ear.typing && (Finished.command(heard, names: apps) || far && Goodbye.rest(of: heard) != nil)
        }
        let part = try await voice.call(
          Request(op: "chunk", samples: newest.data, rate: newest.rate, quick: whole))
        guard utterance == token else { break }
        var text = part.text ?? ""
        let ended = part.ended == true
        await near.look(voice, ended: ended)
        if ended {
          // Start the next utterance. Words said since the pause are replayed, not lost.
          text = try await voice.call(Request(op: "next")).text ?? text
          guard utterance == token else { break }
        }
        if lostBox {
          lostBox = false
          if rescue { ear.handOver() } else { ear.endTyping() }
          rescue = false
        }
        if openBox, typist != nil {
          openBox = false
          ear.startTyping()
        }
        // Right after a request, or in the middle of one, the next words are for Swoop too.
        // A chat can go on for an hour, so there only what is clearly a request counts.
        // Whoever calls is talking to Swoop.
        if !ear.typing,
          far || pursuit != nil && (!chatting || pursuit?.question != nil) || proposal != nil
            || !chatting && ProcessInfo.processInfo.systemUptime - lastDone < 8
        {
          ear.attend()
        }
        let real = near.isReal
        if ended { near.next() }
        if !text.isEmpty, !real || far && onFar?(text, ended) == true {
          // Made up from a noise, taken care of, or Swoop's own voice coming back.
          heard = ""
          if ended { _ = ear.hear("", at: seconds, ended: true) }
          continue
        }
        if heard != text {
          heard = text
        } else if !text.isEmpty, !ear.typing {
          // A pause has started, so look at the screen now rather than after it.
          peek(text)
        }
        if ended, !text.isEmpty {
          lastSaid = text
          if far || once { near.learn() }
        }
        let events = ear.hear(text, at: seconds, ended: ended && !text.isEmpty)
        #if LAB
          if ended, !text.isEmpty { Lab.sent.append(String(format: "heard %.1f s: ", seconds) + text) }
          for event in events { Lab.sent.append(String(format: "  %.1f s ", seconds) + "\(event)") }
        #endif
        take(events)
        if ended, !text.isEmpty {
          said = true
          heard = ""
          if once, !ear.typing { release() }
        }
      }
      guard utterance == token else {
        if !recording { _ = try? await voice.call(Request(op: "cancel")) }
        return
      }
      _ = await near.finish(gently: false, rate: rate)
      await near.look(voice, ended: true)
      var last = try await voice.call(Request(op: "finish")).text ?? ""
      guard utterance == token else { return }
      if !near.isReal { last = "" }
      if !last.isEmpty {
        said = true
        lastSaid = last
      }
      take(ear.hear(last, at: seconds, ended: true))
      if ear.typing { take([.doneTyping]) }
      heard = ""
      if work.isEmpty, pumping == nil, !busy, status == "Finishing…" {
        status = said ? "Ready on this Mac" : near.others.isEmpty ? "No speech detected" : "That " + Self.notYou
      }
      expireCache()
    } catch {
      guard utterance == token, !(error is CancellationError) else { return }
      microphone.stop()
      recording = false
      heard = ""
      typist = nil
      voice.cancel()
      failed = true
      status = "The mic turned off. " + error.localizedDescription
    }
  }

  /// Sort what was heard. Stopping never waits its turn.
  func take(_ events: [Heard]) {
    for event in events {
      switch event {
      case .stop: cancelAction(recording ? "Stopped. Still listening." : "Stopped")
      case .sleep:
        onSleep?()
        release()
        if !busy {
          result = ""
          status = "Microphone off"
        }
      case .ignored: break
      case .yes(let yes) where pursuit != nil && proposal == nil: steer(yes.words)
      case .early where pursuit != nil: break
      case .command(let text, _) where pursuit != nil && !Rules.isStop(text): steer(text)
      default:
        work.append(event)
        pump()
      }
    }
  }
  private func pump() {
    guard pumping == nil else { return }
    pumping = Task {
      while !work.isEmpty { await perform(work.removeFirst()) }
      pumping = nil
    }
  }
  /// Return in the bar, at any time. It starts a request, or adds to, answers, changes or stops
  /// the one that is running.
  func enter(_ raw: String) {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty, !pasted.isEmpty { text = pasted.count > 1 ? "Help me with these images." : "Help me with this image." }
    guard !text.isEmpty else { return }
    let working = busy || proposal != nil || pumping != nil
    if Rules.isStop(text), working || speaking || typist != nil {
      if recording { cancelAction("Stopped. Still listening.") } else { stop() }
      return
    }
    if !working, Ear.confirms(text) == .send {
      // What is in the box, such as a draft that was waiting.
      onYield?()
      take([.yes(.send)])
      return
    }
    guard working else {
      prompt = text
      submit()
      return
    }
    onYield?()
    if let yes = Ear.confirms(text) {
      take([.yes(yes)])
    } else if counting, pursuit == nil {
      // “Sending in 3…” and the user has something else to say.
      cancelAction("Not sent")
      prompt = text
      submit()
    } else if pursuit != nil {
      steer(text)
    } else if busy, canThink, !goal.isEmpty, !live, !share, mode == .auto {
      // A plain command is running. Let the brain fit the two together.
      attach()
      steering.append(text)
      sequence = [.pursue(goal)]
    } else {
      take([.command(text, done: [])])
    }
  }
  /// The user is typing in the bar. A step would take the keyboard from them, so it waits, and
  /// it doesn't run at all when what they typed changes the request.
  func letThemType(_ id: UUID) async throws {
    while composing?() == true {
      try await Task.sleep(for: .milliseconds(100))
      try check(id)
    }
    if !steering.isEmpty { throw Detour() }
  }
  struct Detour: Error {}

  /// Something said while the brain is working changes what it does next.
  private func steer(_ text: String) {
    attach()
    steering.append(mind.spelled(text))
    guard proposal != nil, !busy else { return }
    // It was waiting for “send it” and got a change instead.
    expiry?.cancel()
    proposal = nil
    pursuit?.outdated()
    let id = begin("Changing that…")
    job = Task { do { try await advance(id) } catch { fail(error, id) } }
  }
  /// A new request replaces a step that was waiting for approval.
  private func dismissReview() {
    guard proposal != nil else { return }
    expiry?.cancel()
    proposal = nil
    sequence = []
    endPursuit()
    Desktop.clear()
  }

  /// “Send it”, “delete it” or “do it”: show what is about to happen, count down, then do it.
  func confirm(_ yes: Assent) async {
    guard !busy else { return }
    let waiting = proposal
    if yes != .send, waiting == nil {
      prompt = yes.words
      submit(spoken: true)
      await job?.value
      return
    }
    if let waiting, !yes.approves(waiting.yes) {
      status = "This isn’t the same thing. Say “" + (waiting.yes ?? .act).words + "”."
      return
    }
    refresh()
    expiry?.cancel()
    proposal = nil
    if waiting == nil {
      sequence = []
      completed = []
      expectedPID = target?.pid
      expectedWindow = nil
      goal = ""
    }
    let id = begin("Checking…", timeout: waiting == nil ? 60 : 150)
    job = Task {
      do {
        let step: Proposal
        if let waiting, waiting.action != .send {
          step = waiting
        } else {
          // The last typed words may still be on their way to the box.
          if waiting == nil { try await arrived() }
          step = try await letter(id, expecting: waiting?.details)
        }
        if waiting != nil { tally(step) }
        try await deliver(step, id: id)
        try await advance(id)
      } catch { fail(error, id) }
    }
    await job?.value
  }
  /// Wait until the box stops changing.
  func arrived() async throws {
    guard let current = target else { return }
    var seen = Desktop.pending(in: current)?.text
    for _ in 0..<8 {
      try await Task.sleep(for: .milliseconds(120))
      let now = Desktop.pending(in: current)?.text
      if now == seen { return }
      seen = now
    }
  }
  /// Show what is about to go, count down, then do it. Nothing goes when the user says something
  /// new first or the text changes.
  func deliver(_ first: Proposal, brief: Bool = false, id: UUID) async throws {
    var step = first
    let sends = step.action == .send
    answered = true
    // The conversation is named too, so a wrong one is easy to catch.
    let place = step.place
    result = step.doing + " in " + step.targetName + (place.isEmpty ? "" : " · " + place) + ":\n\n"
      + step.details
    if step.yes == .pay { NSSound(named: "Glass")?.play() }
    guard try await countDown(step.doing, from: step.yes == .pay ? 6 : brief && !sends ? 1 : 3, id) else {
      pursuit?.failed(step.title, "The user said something new first, so it was not done")
      Desktop.acted = false
      return
    }
    refresh()
    if sends { step = try await letter(id, expecting: step.details) }
    if step.yes == .pay, let price = step.price, let label = step.label, let current = target,
      Deed.total(label, on: try await snapshot(current, true).lines) != price
    {
      throw Problem("The price changed, so I didn’t pay. It was " + price + ".")
    }
    if step.yes == .send, let current = step.state?.target, !current.web, step.place != place {
      throw Problem("Another conversation is open now, so I didn’t send it. Say “send it” again.")
    }
    try await attempt(step, approved: true, id: id)
    lastTyped = nil
  }
  /// Time to change your mind. False when the user said something else meanwhile.
  func countDown(_ what: String, from: Int = 3, _ id: UUID) async throws -> Bool {
    if Access.allows(.freely) { return steering.isEmpty }
    counting = true
    defer { counting = false }
    for second in (1...from).reversed() {
      status = what + " in \(second)… Say or type stop to cancel."
      for _ in 0..<10 {
        try await Task.sleep(for: .milliseconds(100))
        try check(id)
        if !steering.isEmpty { return false }
      }
      // Whoever is typing gets to finish first.
      while composing?() == true {
        try await Task.sleep(for: .milliseconds(100))
        try check(id)
      }
    }
    return steering.isEmpty
  }
  /// What “send it” would send right now. It must be the text the user saw.
  func letter(_ id: UUID, expecting: String?) async throws -> Proposal {
    guard let current = target, current.eligible, current.valid, access else {
      throw Problem("I can’t send from here.")
    }
    let view = try await snapshot(current, false)
    try check(id)
    guard var field = Desktop.pending(in: current) else {
      throw Problem("Click into the message first, then say “send it”.")
    }
    if field.text.isEmpty, let lastTyped, lastTyped.pid == current.pid { field.text = lastTyped.text }
    guard !field.text.isEmpty else { throw Problem("There’s nothing written to send.") }
    let dictated = lastTyped.map { $0.pid == current.pid && !$0.text.isEmpty && field.text.contains($0.text) }
    if expecting == nil, dictated != true,
      Desktop.outsidePage(field.field, in: current)
        || (Desktop.searching(field.field) && Desktop.sendButton(near: field.field) == nil)
    {
      // An address or a search the user didn't just dictate isn't a message.
      throw Problem("I don’t see a message to send. Click into it first, then say “send it”.")
    }
    if let expecting, expecting != field.text {
      throw Problem("The text changed, so I didn’t send it. Say “send it” again.")
    }
    if Desktop.shell(field.field, in: current) { return sending(in: current, view: view, field: field, key: Key("return")!) }
    return sending(in: current, view: view, field: field, key: Key("return")!)
  }

  /// A step before the text failed. The brain gets the whole sentence, now if it is complete and
  /// otherwise when the user stops talking.
  private func handOver() async {
    lostBox = true
    guard failed, canThink else { return }
    guard let end = work.firstIndex(where: { $0 == .pause || $0 == .doneTyping }) else {
      rescue = true
      return
    }
    work.removeSubrange(...end)
    if case .yes = work.first { work.removeFirst() }
    await perform(.command(lastSaid, done: []))
  }
  private func perform(_ event: Heard) async {
    switch event {
    case .early(let steps):
      dismissReview()
      await start(steps)
      earlyFailed = failed || proposal != nil
    case .command(let text, let done):
      defer { earlyFailed = false }
      // The first step failed and said why. The rest depended on it, unless the brain can help.
      let stuck = earlyFailed && failed && canThink
      guard !earlyFailed || stuck else { return }
      // Something typed may still be running.
      let before = stops
      while busy { try? await Task.sleep(for: .milliseconds(60)) }
      guard before == stops else { return }
      dismissReview()
      prompt = text
      submit(done: stuck ? [] : done, spoken: true)
      await job?.value
    case .write(let steps, let field):
      defer { earlyFailed = false }
      typist = nil
      guard !earlyFailed else {
        await handOver()
        return
      }
      dismissReview()
      await start(steps + [.write("", field: field)])
      // Without auto-approve the first word waits for the click.
      while proposal != nil { try? await Task.sleep(for: .milliseconds(80)) }
      await job?.value
      if typist == nil { await handOver() }
    // Back in the app after looking elsewhere: what waited for that goes in now.
    case .text(""): await typing { try await $0.type("") }
    case .text(let text): jot { $0.add(text) }
    case .fix(let count, let text): jot { $0.fix(count, text) }
    case .pause:
      jot { $0.pause() }
      guard !draft.isEmpty else { return }
      editor.ahead(draft.pieces)
      waitForQuiet()
    case .settle: await writeDown()
    case .yes(let yes): await confirm(yes)
    case .scratch:
      if draft.scratch() { jot { _ in } } else { await typing { try await $0.scratch() } }
    case .tidy:
      await writeDown()
      await tidy()
    case .doneTyping:
      await writeDown()
      guard let typist else { return }
      self.typist = nil
      openBox = false
      if !typist.total.isEmpty { lastTyped = (typist.target.pid, typist.total.trimmingCharacters(in: .whitespaces)) }
      answered = false
      result = typist.summary
      status = "Ready on this Mac"
      expireCache()
    default: break
    }
  }
  private func start(_ steps: [Intent]) async {
    guard !steps.isEmpty else { return }
    refresh()
    Desktop.clear()
    result = ""
    answered = false
    learned = ""
    completed = []
    replying = false
    finding = nil
    endPursuit()
    mind.refresh()
    expectedPID = target?.pid
    expectedWindow = nil
    goal = ""
    earlier = Earlier(
      text: steps.compactMap {
        switch $0 {
        case .app(let name): return "open " + name
        case .action(let action): return action.summary
        default: return nil
        }
      }.joined(separator: " and "))
    sequence = steps
    let id = begin("Working locally…")
    job = Task {
      do { try await advance(id) } catch { fail(error, id) }
    }
    await job?.value
  }
  /// Keep words for the box until the thought is complete.
  private func jot(_ change: (inout Draft) -> Void) {
    guard let typist else { return }
    if draft.isEmpty {
      editor.enabled = polishes
      editor.begin(mind.vault)
    }
    change(&draft)
    failed = false
    result = ""
    status = draft.isEmpty ? "Typing in " + typist.target.name : "Listening. I’ll type it in " + typist.target.name + " when you pause."
  }
  private func waitForQuiet() {
    quietly?.cancel()
    quietly = Task {
      var quiet = 0
      while quiet < 12 {
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { return }
        quiet = heard.isEmpty ? quiet + 1 : 0
      }
      take([.settle])
    }
  }
  /// The thought is complete: put it in order, then type it.
  private func writeDown() async {
    quietly?.cancel()
    guard let typist, !draft.isEmpty else { return }
    let pieces = draft.take()
    let before = stops
    status = "Cleaning it up…"
    let text = await editor.finish(pieces)
    guard before == stops, self.typist === typist, !text.isEmpty else { return }
    let words = manner.expand(Polish.fit(text, after: typist.before))
    await typing {
      try await $0.type(words)
      $0.mark()
    }
    records.add(.dictation, words, app: typist.target.name, hidden: failed && Typist.nearPassword)
    guard failed else { return }
    // Nothing that was said gets lost.
    lastFlow = words
    status += " Press ⌃⌘V to type it somewhere else."
  }
  private func typing(_ change: (Typist) async throws -> Void) async {
    guard let typist else { return }
    do {
      try await change(typist)
      failed = false
      status =
        typist.waiting
        ? "Paused. Click back into " + typist.target.name + "." : "Typing in " + typist.target.name
      result = ""
    } catch {
      self.typist = nil
      lostBox = true
      failed = true
      status = error.localizedDescription
    }
  }
  private func tidy() async {
    guard let typist, !typist.total.isEmpty else { return }
    let id = begin("Cleaning that up…")
    do {
      let task =
        "Rewrite this dictated text with correct punctuation, capitals and obvious mishearings fixed. Keep the wording and every idea. Return only the text, in one line."
      var clean = ""
      if canThink {
        let reply = try await brain.ask(
          "SAID: " + task + " Put it in \"say\", with no steps.\nTEXT: " + typist.total) { _ in }
        clean = Plan(reply)?.say ?? ""
        brain.fresh()
      } else {
        clean = try await think(Request(op: "ask", text: task, context: typist.total)).text ?? ""
      }
      try check(id)
      let text = Session.oneLine(clean)
      guard text.count > typist.total.count / 2, text.count < typist.total.count * 2 + 40 else {
        throw Problem("That didn’t come out cleaner, so I left it.")
      }
      try await typist.replace(with: text)
      end("Typing in " + typist.target.name)
    } catch { fail(error, id) }
  }
  /// Tidy spaces but keep the lines, for a letter or a list.
  static func lines(_ text: String) -> String {
    var out = [String]()
    for line in text.components(separatedBy: .newlines).map(oneLine) where !line.isEmpty || out.last?.isEmpty == false {
      out.append(line)
    }
    while out.last?.isEmpty == true { out.removeLast() }
    return out.joined(separator: "\n")
  }
  static func oneLine(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
      .trimmingCharacters(in: CharacterSet(charactersIn: "\"“” "))
  }

  /// End what Swoop is doing and leave the mic as it is.
  func cancelAction(_ message: String) {
    let interrupted = busy
    if busy { unlearn() }
    let chat = pursuit?.chat?.log.tail(1500, apart: "\n\n", tidy: true) ?? ""
    closeReply(chat.isEmpty ? "You stopped it." : chat)
    stops += 1
    counting = false
    run = UUID()
    job?.cancel()
    job = nil
    watchdog?.cancel()
    watchdog = nil
    expiry?.cancel()
    work = []
    earlyFailed = false
    if typist != nil { lostBox = true }
    typist = nil
    openBox = false
    finding = nil
    endPursuit()
    busy = false
    failed = false
    proposal = nil
    sequence = []
    completed = []
    expectedPID = nil
    expectedWindow = nil
    goal = ""
    result = chat
    answered = !chat.isEmpty
    status = chat.isEmpty ? message : "Stopped the chat"
    usingImage = false
    Desktop.clear()
    if interrupted {
      // Ending the helper is the only way to end an answer it is still writing.
      if model.loaded { model.cancel() }
      prepareModels()
    }
  }
}
