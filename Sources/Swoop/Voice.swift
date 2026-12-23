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

  func listen() {
    guard !recording, !busy, proposal == nil else { return }
    refresh()
    guard mic else {
      failed = true
      status = "Allow Microphone access"
      requestMic()
      return
    }
    do {
      let stream = try microphone.start()
      let token = UUID()
      utterance = token
      recording = true
      failed = false
      answered = false
      prompt = ""
      result = ""
      heard = ""
      completed = []
      sequence = []
      status = "Listening…"
      cacheExpiry?.cancel()
      player?.stop()
      speaking = false
      let once = !continuous
      hearing = Task { await follow(stream, token, once: once) }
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

  private func follow(_ stream: AsyncStream<Microphone.Chunk>, _ token: UUID, once: Bool) async {
    let apps = await Task.detached { Set(AppInventory.installed().map { Rules.normal($0.name) }) }
      .value
    let vault = mind.vault
    var ear = Ear(eager: eagerness) { name in
      apps.contains(Rules.normal(name)) || apps.contains("google " + Rules.normal(name))
        || Sites.find(name) != nil || vault.note(named: name)?.bundle != nil
    }
    var seconds = 0.0
    var said = false
    var hush = Hush()
    var recent = [Microphone.Chunk]()
    do {
      _ = try await voice.call(Request(op: "begin"))
      for await chunk in stream {
        guard utterance == token else { break }
        seconds += Double(chunk.data.count / 4) / chunk.rate
        if hush.isIdle(chunk.level, talking: !heard.isEmpty) {
          // Keep the last moments, so the first word isn't clipped when talking starts.
          recent = recent.suffix(5) + [chunk]
          continue
        }
        for early in recent {
          _ = try await voice.call(Request(op: "chunk", samples: early.data, rate: early.rate))
        }
        recent = []
        let part = try await voice.call(
          Request(op: "chunk", samples: chunk.data, rate: chunk.rate))
        guard utterance == token else { break }
        var text = part.text ?? ""
        let ended = part.ended == true
        if ended {
          // Start the next utterance. Words said since the pause are replayed, not lost.
          text = try await voice.call(Request(op: "next")).text ?? text
          guard utterance == token else { break }
        }
        if lostBox {
          lostBox = false
          ear.endTyping()
        }
        if openBox, typist != nil {
          openBox = false
          ear.startTyping()
        }
        // Right after a request, or in the middle of one, the next words are for Swoop too.
        if !ear.typing,
          pursuit != nil || proposal != nil || ProcessInfo.processInfo.systemUptime - lastDone < 8
        {
          ear.attend()
        }
        if heard != text { heard = text }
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
      let last = try await voice.call(Request(op: "finish")).text ?? ""
      guard utterance == token else { return }
      if !last.isEmpty { said = true }
      take(ear.hear(last, at: seconds, ended: true))
      if ear.typing { take([.doneTyping]) }
      heard = ""
      if work.isEmpty, pumping == nil, !busy, status == "Finishing…" {
        status = said ? "Ready on this Mac" : "No speech detected"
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
        release()
        if !busy {
          result = ""
          status = "Microphone off"
        }
      case .ignored: break
      case .yes(let delete) where pursuit != nil && proposal == nil: steer(delete ? "delete it" : "send it")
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
  /// Something said while the brain is working changes what it does next.
  private func steer(_ text: String) {
    steering.append(mind.vault.fix(text))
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

  /// “Send it” or “delete it”: show what is about to happen, count down, then do it.
  func confirm(delete: Bool) async {
    guard !busy else { return }
    let waiting = proposal
    if delete, waiting == nil {
      prompt = "delete it"
      submit(spoken: true)
      await job?.value
      return
    }
    if let waiting, (waiting.yes == .delete) != delete {
      status =
        waiting.yes == nil
        ? "Click Approve for this one." : waiting.yes == .delete
          ? "This deletes something. Say “delete it”." : "This sends something. Say “send it”."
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
        var step: Proposal
        if let waiting, waiting.action != .send {
          step = waiting
        } else {
          // The last typed words may still be on their way to the box.
          if waiting == nil, let current = target {
            var seen = Desktop.pending(in: current)?.text
            for _ in 0..<8 {
              try await Task.sleep(for: .milliseconds(120))
              let now = Desktop.pending(in: current)?.text
              if now == seen { break }
              seen = now
            }
          }
          step = try await letter(id, expecting: waiting?.details)
        }
        answered = true
        result = (delete ? "Deleting" : "Sending") + " in " + step.targetName + ":\n\n" + step.details
        for second in [3, 2, 1] {
          status = (delete ? "Deleting" : "Sending") + " in \(second)… Say stop to cancel."
          try await Task.sleep(for: .seconds(1))
          try check(id)
        }
        refresh()
        if step.action == .send { step = try await letter(id, expecting: step.details) }
        try await attempt(step, approved: true, id: id)
        lastTyped = nil
        try await advance(id)
      } catch { fail(error, id) }
    }
    await job?.value
  }
  /// What “send it” would send right now. It must be the text the user saw.
  private func letter(_ id: UUID, expecting: String?) async throws -> Proposal {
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
    return sending(in: current, view: view, field: field, key: Key("return")!)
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
      dismissReview()
      prompt = text
      submit(done: stuck ? [] : done, spoken: true)
      await job?.value
    case .write(let steps, let field):
      defer { earlyFailed = false }
      typist = nil
      guard !earlyFailed else {
        lostBox = true
        return
      }
      dismissReview()
      await start(steps + [.write("", field: field)])
      // Without auto-approve the first word waits for the click.
      while proposal != nil { try? await Task.sleep(for: .milliseconds(80)) }
      await job?.value
      if typist == nil { lostBox = true }
    case .text(let text): await typing { try await $0.type(text) }
    case .fix(let count, let text): await typing { try await $0.fix(count, text) }
    case .pause: typist?.mark()
    case .yes(let delete): await confirm(delete: delete)
    case .scratch: await typing { try await $0.scratch() }
    case .tidy: await tidy()
    case .doneTyping:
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
    result = ""
    status = message
    usingImage = false
    Desktop.clear()
    if interrupted {
      // Ending the helper is the only way to end an answer it is still writing.
      if model.loaded { model.cancel() }
      prepareModels()
    }
  }
}
