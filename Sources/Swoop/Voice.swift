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
    var ear = Ear(eager: eagerness) { name in
      apps.contains(Rules.normal(name)) || apps.contains("google " + Rules.normal(name))
        || Sites.find(name) != nil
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
        if heard != text { heard = text }
        take(ear.hear(text, at: seconds, ended: ended && !text.isEmpty))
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
      case .stop: cancelAction("Stopped. Still listening.")
      case .sleep:
        release()
        if !busy {
          result = ""
          status = "Microphone off"
        }
      case .ignored: break
      case .manual(let message):
        answered = false
        result = message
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
  /// A new request replaces a step that was waiting for approval.
  private func dismissReview() {
    guard proposal != nil else { return }
    expiry?.cancel()
    proposal = nil
    sequence = []
    Desktop.clear()
  }

  private func perform(_ event: Heard) async {
    switch event {
    case .early(let steps):
      dismissReview()
      await start(steps)
      earlyFailed = failed || proposal != nil
    case .command(let text, let done):
      defer { earlyFailed = false }
      // The first step failed and said why. The rest depended on it.
      guard !earlyFailed else { return }
      dismissReview()
      prompt = text
      submit(done: done, spoken: true)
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
    case .pause: typist?.mark()
    case .scratch: await typing { try await $0.scratch() }
    case .tidy: await tidy()
    case .doneTyping:
      guard let typist else { return }
      self.typist = nil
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
      let reply = try await think(
        Request(
          op: "ask",
          text:
            "Rewrite this dictated text with correct punctuation, capitals and obvious mishearings fixed. Keep the wording and every idea. Return only the text, in one line.",
          context: typist.total))
      try check(id)
      let text = Session.oneLine(reply.text ?? "")
      guard text.count > typist.total.count / 2, text.count < typist.total.count * 2 + 40 else {
        throw Problem("That didn’t come out cleaner, so I left it.")
      }
      try await typist.replace(with: text)
      end("Typing in " + typist.target.name)
    } catch { fail(error, id) }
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
    finding = nil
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
      model.cancel()
      prepareModels()
    }
  }
}
