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
  var eagerness: Ear.Eager {
    guard streaming, [.auto, .assist, .steps].contains(mode) else { return .none }
    // “Open Safari and open Notes on my Mac mini” only says at the end that none of it is for here.
    if others?().isEmpty == false { return .none }
    return autoApprove ? .opens : quick ? .simple : .none
  }

  /// `keeping` leaves the mic on for one request after another, whatever the setting says.
  /// With `far`, a call does the listening and nothing here opens a microphone. `here` is a call on this Mac.
  func listen(keeping: Bool = false, far: Bool = false, here: Bool = false) {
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
      let stream = far ? microphone.far(here: here) : try microphone.start()
      let token = UUID()
      let before = settling ? hearing : nil
      utterance = token
      recording = true
      settling = false
      cutOff = false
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
      hearing = Task {
        // One listener at a time. What is said meanwhile waits.
        await before?.value
        await follow(stream, token, once: once, far: far)
      }
      if once {
        Task {
          try? await Task.sleep(for: .seconds(30))
          if self.utterance == token, self.recording {
            // The time ran out in the middle of it, so a prompt stays in its box.
            self.cutOff = true
            self.release()
          }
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
    settling = true
    if !busy, typist == nil, !failed, result.isEmpty, word == nil { status = "Finishing…" }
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
    if !busy, !failed, word == nil { status = "Ready on this Mac" }
    return words
  }

  private func follow(_ stream: AsyncStream<Microphone.Chunk>, _ token: UUID, once: Bool, far: Bool = false) async {
    defer { if !recording { settling = false } }
    let installed = await Task.detached { AppInventory.installed().map(\.name) }.value
    let apps = Set(installed.map(Rules.normal))
    mind.apps = installed
    let vault = mind.vault
    var ear = Ear(eager: eagerness) { name in
      // “Open Swoop” may still become “open Swoop settings”.
      Rules.normal(name) != "swoop" && (apps.contains(Rules.normal(name)) || apps.contains("google " + Rules.normal(name))
        || Sites.find(name) != nil || Sites.assistant(name) != nil || vault.note(named: name)?.bundle != nil)
    }
    if !far {
      do { try await microphone.ready() } catch {
        if utterance == token { (recording, failed, status) = (false, true, error.localizedDescription) }
        return
      }
    }
    var seconds = 0.0
    var said = false
    var attended = 0.0
    let near = NearVoice(microphone, preferences, known: known)
    var rate = 48000.0
    var judged = ""
    var whole = false
    /// What was said since they pressed to talk. Nil while they aren't talking.
    var turn: [String]?
    var turnEnd = TurnEnd()
    /// The speech model has words that it may still change.
    var unread = false
    func prepare(_ text: String, _ ended: Bool) {
      if lostBox {
        lostBox = false
        if rescue { ear.handOver() } else { ear.endTyping() }
        rescue = false
      }
      if openBox, typist != nil {
        openBox = false
        ear.startTyping(prompt: openPrompt)
      }
      // Right after a request, or in the middle of one, the next words are for Swoop too.
      // A chat can go on for an hour, so there only what is clearly a request counts.
      // Whoever calls is talking to Swoop.
      if !ear.typing,
        far || keeps || counting || pursuit != nil && (!chatting || pursuit?.question != nil) || proposal != nil
          || !chatting && ProcessInfo.processInfo.systemUptime - lastDone < 8
      {
        ear.attend()
        attended = ProcessInfo.processInfo.systemUptime
      } else if heard.isEmpty, text.isEmpty, ProcessInfo.processInfo.systemUptime - attended > 2 {
        ear.rest()
      }
      ear.hasDraft = ended && Ear.confirms(text) == .send && hasDraft
      (ear.isBusy, ear.isUrgent, ear.isWorking, ear.expected) = (pursuit != nil && typist == nil, counting, works || pumping != nil || speaking || soon != nil, expected)
    }
    /// Their turn is over, so Swoop acts on all of it.
    func send(_ parts: [String]) async throws {
      var pieces = parts
      // This also reads the sound that no reading has covered yet.
      if guessesEnd { await near.look(voice, ended: true) }
      let last = try await voice.call(Request(op: "finish")).text ?? ""
      _ = try await voice.call(Request(op: "begin", names: mind.expected, who: false))
      guard utterance == token else { return }
      // While Swoop guesses, what isn't a voice was never taken, and neither was its own.
      if !last.isEmpty, !guessesEnd || isWords(last, after: parts) { pieces.append(last) }
      let raw = guessesEnd || near.mayBeSpeech ? TurnEnd.joined(pieces, names: apps) : ""
      near.next()
      turnEnd.clear()
      unread = false
      heard = ""
      guard !raw.isEmpty else { return }
      #if LAB
        Lab.note("sent “\(raw)”")
        if CommandLine.arguments.contains("--listen") { return }
      #endif
      prepare(raw, true)
      if onFar?(raw, true) == true { return }
      guard let text = TurnEnd.request(raw) else { return }
      lastSaid = text
      said = true
      if guessesEnd { near.learn() }
      take(ear.hear(text, at: seconds, ended: true))
      // On the phone they are done when their turn is.
      if ear.hasPrompt { take(ear.close()) }
    }
    /// Not made up from a noise, and not Swoop's own voice coming back. In the middle of a turn a quiet word counts too.
    func isWords(_ text: String, after parts: [String]) -> Bool {
      (near.isReal || !parts.isEmpty && near.mayBeSpeech && !near.isOthers) && isEcho?(text) != true
    }
    /// The microphone stays open, and Swoop tells from the words and the silence when they are done.
    func guess(_ chunk: Microphone.Chunk) async throws {
      var all = turn ?? []
      var newest = ""
      // Nothing while nobody talks, so an open call costs almost nothing.
      for piece in near.hear(chunk, talking: unread) {
        let part = try await voice.call(Request(op: "chunk", samples: piece.data, rate: piece.rate))
        guard utterance == token else { return }
        newest = part.text ?? ""
        unread = !newest.isEmpty
        await near.look(voice, ended: part.ended == true)
        guard utterance == token else { return }
        guard part.ended == true else { continue }
        let text = try await voice.call(Request(op: "next")).text ?? newest
        guard utterance == token else { return }
        if !text.isEmpty, isWords(text, after: all) { all.append(text) }
        near.next()
        (newest, unread) = ("", false)
      }
      turn = all
      if !newest.isEmpty, !isWords(newest, after: all) { newest = "" }
      let text = TurnEnd.joined(all + [newest], names: apps)
      // This also stops Swoop when they talk over it, and hides a password.
      let shown = !text.isEmpty && onFar?(text, false) == true ? "" : text
      if heard != shown { heard = shown }
      if text != judged {
        judged = text
        whole = Finished.command(text, names: apps) || Goodbye.rest(of: text) == ""
      }
      guard turnEnd.hear(text, voice: near.isTalking, at: seconds, command: whole, answers: expected.contains(Rules.normal(text))) else { return }
      turn = []
      unread = false
      try await send(all)
    }
    do {
      _ = try await voice.call(Request(op: "begin", names: mind.expected, who: known.isOn && (!far || microphone.isHere)))
      for await chunk in stream {
        guard utterance == token else { break }
        seconds += Double(chunk.data.count / 4) / chunk.rate
        rate = chunk.rate
        if far, takesTurns {
          switch chunk.mark {
          case .begins:
            turn = []
            turnEnd.clear()
            heard = ""
            near.next()
            // The small model loses a first word that comes without any quiet before it.
            _ = try await voice.call(Request(op: "chunk", samples: Microphone.Chunk([Float](repeating: 0, count: 4800), rate: 16000).data, rate: 16000))
            guard utterance == token else { break }
          case .ends:
            guard let pieces = turn else { continue }
            turn = nil
            try await send(pieces)
          case nil where guessesEnd:
            guard !chunk.data.isEmpty else { continue }
            try await guess(chunk)
          case nil:
            guard let pieces = turn, !chunk.data.isEmpty else { continue }
            _ = near.hear(chunk, talking: true)
            // They pressed to talk, so a quiet voice goes through too.
            let part = try await voice.call(Request(op: "chunk", samples: chunk.data, rate: chunk.rate))
            guard utterance == token else { break }
            var all = pieces
            if part.ended == true {
              let piece = try await voice.call(Request(op: "next")).text ?? part.text ?? ""
              guard utterance == token else { break }
              if !piece.isEmpty { all.append(piece) }
              turn = all
            } else if let text = part.text, !text.isEmpty {
              all.append(text)
            }
            let text = all.joined(separator: " ")
            let shown = !text.isEmpty && onFar?(text, false) == true ? "" : text
            if heard != shown { heard = shown }
          }
          continue
        }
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
        prepare(text, ended)
        let real = near.isReal
        #if LAB
          if ended, !real || text.isEmpty { Lab.sent.append(String(format: "ignored %.1f s: ", seconds) + text + near.why) }
        #endif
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
          if far || once || keeps { near.learn() }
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
      #if LAB
        if !last.isEmpty { Lab.sent.append(String(format: "last %.1f s: ", seconds) + last + near.why) }
      #endif
      if !near.isReal { last = "" }
      if !last.isEmpty {
        said = true
        lastSaid = last
      }
      take(ear.hear(last, at: seconds, ended: true))
      // Hanging up or running out of time isn't the same as being done.
      if ear.typing { take(far || cutOff ? [.doneTyping] : ear.close()) }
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

  /// Short words that are for Swoop right now, because it asked something, counts down or waits for one.
  private var expected: Set<String> {
    var all = Set<String>()
    if pursuit?.question != nil { all.formUnion(["yes", "yeah", "yep", "no", "okay", "ok", "right"]) }
    if counting { all.formUnion(Self.refusals) }
    if works || soon != nil { all.formUnion(ShortAnswer.holds.union(ShortAnswer.waits)) }
    if proposal == nil {
      if about(.goOn) != nil { all.formUnion(ShortAnswer.goes) }
      if !works, about(.forget) != nil { all.formUnion(ShortAnswer.forgets) }
      if about(.no, spoken: true) != nil { all.formUnion(ShortAnswer.yeses.union(ShortAnswer.noes).union(ShortAnswer.laters)) }
    } else if !busy {
      // “Go ahead” is the yes for a step that waits, before it is one for the queue. A bare “yes” may be meant for
      // somebody else, so it only gets the hint how to say it.
      all.formUnion(["yes", "yes please", "no"])
    }
    return all
  }
  /// Another yes for what is being counted down already.
  private static func agrees(_ text: String) -> Bool {
    Ear.confirms(text) != nil || CallVoice.reply(text) == true || ["ok", "okay", "right"].contains(Rules.normal(text))
      || [.goOn, .yes].contains(ShortAnswer(text))
  }
  /// Sort what was heard. Stopping never waits its turn.
  func take(_ events: [Heard]) {
    for event in events {
      switch event {
      case .command, .yes, .stop, .halt: sawNews()
      default: break
      }
      if counting {
        switch event {
        case .yes where isHeld:
          say(aside: "This is paused. Say “go on”, and I’ll do it.", isReply: true)
          continue
        case .yes: continue
        // “Go ahead” ends a “hold on” first.
        case .command(let text, _) where Self.agrees(text) && !(isHeld && ShortAnswer(text) == .goOn): continue
        default: break
        }
      }
      // “Pause”, “after that …” and “keep approving …” have nothing to do with the running request.
      if works, case .command(let text, _) = event, let said = aside(text, spoken: true) {
        say(aside: said, isReply: true)
        continue
      }
      switch event {
      // Nothing runs, so it is the answer to “Say “go on” or “forget it””.
      case .stop where stopIsNo(spoken: true):
        work.append(.command("Stop", done: []))
        pump()
      case .stop: cancelAction(recording ? "Stopped. Still listening." : "Stopped")
      case .halt:
        cancelAction("Stopped")
        halt()
      case .sleep:
        onSleep?()
        release()
        if !busy {
          (prompt, result, answered, lasting) = ("", "", false, false)
          status = "Microphone off"
        }
      case .ignored: break
      case .yes(let yes) where pursuit != nil && proposal == nil: steer(yes.words)
      case .early where pursuit != nil: break
      // “Never mind” may also be the answer to an open question, so the ear hands it over as words. Now something runs.
      case .command(let text, _) where works && Rules.isStop(text): cancelAction(recording ? "Stopped. Still listening." : "Stopped")
      case .command(let text, _) where refuses(text): cancelAction(recording ? "Cancelled. Still listening." : "Cancelled")
      case .command(let text, _) where givesUp(text) && !counting: cancelAction(recording ? "Stopped. Still listening." : "Stopped")
      case .command(let text, _) where pursuit != nil && !Rules.isStop(text): steer(text)
      case .command(let text, _) where counting && !Rules.isStop(text):
        // “Sending in 3…”, and they have something else to say.
        cancelAction("Not sent")
        guard !Self.isRefusal(text) else { continue }
        // Its first step may have been in line, and went with that.
        work.append(.command(text, done: []))
        pump()
      default:
        if case .yes = event { saidYes = ProcessInfo.processInfo.systemUptime }
        work.append(event)
        pump()
      }
    }
  }
  /// “Stop everything”: what Swoop keeps doing rests as well, until they say “go on”.
  func halt() {
    guard let said = onStanding?(.pause) else { return }
    (prompt, result, answered) = ("", "Stopped. " + said, false)
  }
  private func pump() {
    guard pumping == nil else { return }
    pumping = Task {
      while !work.isEmpty { await perform(work.removeFirst()) }
      pumping = nil
      objectWillChange.send()
    }
  }
  /// Return in the bar, at any time. It starts a request, or adds to, answers, changes or stops
  /// the one that is running.
  func enter(_ raw: String) {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.isEmpty, !pasted.isEmpty { text = pasted.count > 1 ? "Help me with these images." : "Help me with this image." }
    guard !text.isEmpty else { return }
    text = Ear.called(text) ?? text
    sawNews()
    let working = busy || proposal != nil || pumping != nil
    if Rules.isStop(text) || works && Ear.onlyStops(text), working || speaking || typist != nil {
      if recording { cancelAction("Stopped. Still listening.") } else { stop() }
      if Rules.stopsAll(text) { halt() }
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
    if refuses(text) {
      if recording { cancelAction("Cancelled. Still listening.") } else { stop("Cancelled") }
      return
    }
    // “Go on” during “Sending in 3…” is one more yes for that, and never for something else that waits.
    if counting, Self.agrees(text), !(isHeld && ShortAnswer(text) == .goOn) {
      onYield?()
      if isHeld { say(aside: "This is paused. Say “go on”, and I’ll do it.", isReply: true) }
      return
    }
    // “Go ahead” is the yes for a step that waits, before it is one for the queue. Typed for that step, a “yes” is one too.
    let yes = Ear.confirms(text) ?? (proposal != nil && !busy && ShortAnswer(text) == .yes ? .act : nil)
    if proposal == nil || yes == nil, let said = aside(text) {
      say(aside: said, isReply: true)
      onYield?()
      return
    }
    if givesUp(text), !counting {
      if recording { cancelAction("Stopped. Still listening.") } else { stop() }
      return
    }
    onYield?()
    if let yes {
      take([.yes(yes)])
    } else if counting, pursuit == nil {
      // “Sending in 3…” and the user has something else to say.
      cancelAction("Not sent")
      guard !Self.isRefusal(text) else { return }
      prompt = text
      submit()
    } else if pursuit?.question != nil || chatting || proposal != nil && !busy || !pasted.isEmpty {
      // The answer to what was asked, or something for the chat that is going on.
      steer(text)
    } else if busy, canThink, !goal.isEmpty, !live, !share, mode == .auto {
      sort(text)
    } else if pursuit != nil {
      steer(text)
    } else {
      take([.command(text, done: [])])
    }
  }
  /// It belongs to the request that is running.
  private func join(_ text: String) {
    guard pursuit == nil else { return steer(text) }
    guard busy, !goal.isEmpty else { return take([.command(text, done: [])]) }
    // A plain command is running. Let the brain fit the two together.
    attach()
    visit?.words += "\n" + text
    steering.append(text)
    sequence = [.pursue(goal)]
  }
  /// Something typed while a request runs: a question, “never mind”, something for later, something
  /// else instead, or a change to it. The next step waits the second it takes to tell.
  private func sort(_ text: String) {
    typed.append((text, run, stops))
    guard typed.count == 1 else { return }
    Task {
      // One after the other, since the second may be about what the first one changed.
      while let next = typed.first {
        let found = next.stops == stops ? await sorted(next.text) : nil
        // They stopped it meanwhile, and that was the end of it.
        if next.stops == stops {
          obey(next.text, found, for: next.task)
          // It ended the request itself, so the ones after it are about what came instead.
          if next.stops != stops { typed = typed.map { $0.stops == next.stops ? ($0.text, run, stops) : $0 } }
        }
        typed.removeFirst()
      }
    }
  }
  /// What the small model makes of it.
  private func sorted(_ text: String) async -> Interjection? {
    let context = Interjection.prompt(
      task: ownWords, done: completed, now: status, conversation: conversation.text(limit: 2000),
      screen: scene?.description ?? "", typed: text)
    var reply: String?
    // When one can't be reached, the next one has a go.
    for _ in 0..<2 where reply == nil { reply = try? await sorter.ask(context) { _ in } }
    sorter.fresh()
    #if LAB
      Lab.sent.append("  typed “" + text + "”: " + (reply ?? "not sorted"))
    #endif
    return reply.flatMap(Interjection.init)
  }
  private func obey(_ text: String, _ found: Interjection?, for task: UUID) {
    // Outside full access only their own words count as a yes, so those are what is kept.
    let wish = found.map { FullAccess.isOn && !$0.request.isEmpty ? $0.request : text } ?? text
    // The request ended while this was sorted.
    guard run == task, works else {
      if let found, found.kind == .question { return say(aside: found.answer, isReply: true) }
      guard found?.kind != .cancel else { return }
      // It was meant for a request that is over, so it is one of its own. The conversation says what it is about.
      let own = found?.kind == .add ? text : wish
      guard works, queue.count < 20 else { return take([.command(own, done: [])]) }
      queue.append(own)
      return say(aside: Asks.comes(own, behind: queue.count - 1), isReply: true)
    }
    switch found?.kind {
    case .question?:
      say(aside: found?.answer ?? "", isReply: true)
      conversation.add(text, did: [], answer: found?.answer ?? "")
    case .cancel?:
      if recording { cancelAction("Stopped. Still listening.") } else { stop() }
    case .queue?:
      guard queue.count < 20 else { return say(aside: "There are already 20 things in line.", isReply: true) }
      queue.append(wish)
      say(aside: isQueueHeld ? "It’s in line, and all of them wait for your “go on”: " + wish : Asks.comes(wish, behind: queue.count - 1), isReply: true)
    case .change?:
      let hides = isPrivate
      conversation.add(
        hides ? "Something with a password" : goal, did: completed,
        answer: "(The user stopped this and wanted something else instead" + (hides ? ")" : ": " + text + ")"))
      // What was in line still comes after the new one.
      let held = isQueueHeld
      cancelAction("Doing that instead…")
      isQueueHeld = held
      prompt = wish
      submit()
    case .add?, nil: join(text)
    }
  }
  /// Only a no, with nothing to do instead.
  static func isRefusal(_ text: String) -> Bool { refusals.contains(Rules.normal(text)) || ShortAnswer(text).map { [.no, .later, .forget].contains($0) } == true }
  private static let refusals: Set<String> = [
    "no", "nope", "no thanks", "no wait", "wait", "not yet", "not now", "don t", "do not", "no don t", "don t send it", "do not send it", "don t send it yet", "do not send it yet", "don t send that", "no don t send it",
  ]
  /// The user is typing in the bar. A step would take the keyboard from them, so it waits, and
  /// it doesn't run at all when what they typed changes the request.
  func letThemType(_ id: UUID, _ request: Proposal) async throws {
    let waited = try await settled(id)
    if !steering.isEmpty { throw Detour.said }
    guard waited else { return }
    switch request.action {
    // An app or a page opens the same way from anywhere. The rest was meant for the screen from before.
    case .open, .browse: return
    default: throw Detour.left
    }
  }
  /// Wait while they paused this, are typing or a message of theirs is being sorted. True when it was paused.
  func settled(_ id: UUID) async throws -> Bool {
    let waited = try await waitForThem(id)
    while composing?() == true || !typed.isEmpty {
      // Ready by the time they press Return.
      if composing?() == true { sorter.warm() }
      try await Task.sleep(for: .milliseconds(100))
      try check(id)
    }
    return waited
  }
  /// The person said to hold still. The request waits and keeps everything it has. True when
  /// it did wait, so what is on the screen may be different now.
  @discardableResult
  func waitForThem(_ id: UUID) async throws -> Bool {
    guard isHeld else { return false }
    let before = status
    while isHeld {
      let words = "Paused. Say “go on” when I should."
      if status != words { status = words }
      try await Task.sleep(for: .milliseconds(120))
      try check(id)
    }
    status = before
    allow(150, id)
    refresh()
    if pursuit?.chat == nil, let home = pursuit?.home ?? expectedPID, let now = target?.pid, now != home { theirs = now }
    return true
  }
  /// They went to another app while this was paused. The request's own app comes back to the
  /// front, so the request goes on where it was and never in their window.
  func comeBack(_ id: UUID) async throws {
    refresh()
    guard pursuit?.chat == nil, let home = pursuit == nil ? expectedPID : pursuit?.home, target?.pid != home,
      NSRunningApplication(processIdentifier: home)?.isTerminated == false
    else { return }
    repeat {
      try await waitForThem(id)
      try await Task.sleep(for: .milliseconds(100))
      try check(id)
    } while isHeld
    await Desktop.front(home)
    try check(id)
    refresh()
  }
  /// Why a step that was ready did not run.
  enum Detour: LocalizedError {
    /// They said something new for this request.
    case said
    /// They paused first, which says nothing about the step.
    case left
    var errorDescription: String? { "You paused me right then, so I didn’t do that step. Say it again." }
  }

  /// Something said while the brain is working changes what it does next.
  private func steer(_ text: String) {
    attach()
    visit?.words += "\n" + text
    // The answer to “What’s the password?” is one, whatever it looks like. It never goes to the disk.
    if let question = pursuit?.question, ActionPolicy.secret(question) { sealed = true }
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
    guard let step = proposal else { return }
    expiry?.cancel()
    proposal = nil
    sequence = []
    endPursuit()
    Desktop.clear()
    leave(stopped: true)
    // They asked for something else instead of saying yes, and shouldn't have to wonder about this one.
    say(aside: "I didn’t do this: " + step.title + ".", isReply: true)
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
    isHeld = false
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
          step.created = ProcessInfo.processInfo.systemUptime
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
      pursuit?.overtaken(step.title)
      Desktop.acted = false
      // It doesn't go out like this any more.
      (result, answered) = ("", false)
      return
    }
    // They paused meanwhile. What the screen shows after that is what gets checked.
    if try await waitForThem(id) || strayed {
      try await comeBack(id)
      step.created = ProcessInfo.processInfo.systemUptime
    }
    refresh()
    if sends, !step.boxless { step = try await letter(id, expecting: step.details) }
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
        // “Hold on” stops the clock as well.
        if isHeld { try await waitForThem(id) }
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
  /// Whether what Swoop typed last is still in the box in front.
  private var hasDraft: Bool {
    guard let lastTyped, let front = Target(NSWorkspace.shared.frontmostApplication), front.pid == lastTyped.pid, let field = Desktop.pending(in: front) else { return false }
    func plain(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    let typed = plain(lastTyped.text)
    return !typed.isEmpty && plain(field.text).contains(typed)
  }
  /// The same for a prompt. Some boxes don't say what they hold, and then the app has to be the right one.
  private var hasPrompt: Bool {
    if hasDraft { return true }
    guard let lastTyped, !lastTyped.text.isEmpty, let front = Target(NSWorkspace.shared.frontmostApplication), front.pid == lastTyped.pid else { return false }
    return Desktop.pending(in: front)?.text.isEmpty == true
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
    // Claude may be sending only a picture, or be in a box that doesn't say what it holds.
    guard !field.text.isEmpty || pursuit != nil else { throw Problem("There’s nothing written to send.") }
    let dictated = lastTyped.map { $0.pid == current.pid && !$0.text.isEmpty && field.text.contains($0.text) }
    if expecting == nil, dictated != true,
      Desktop.outsidePage(field.field, in: current)
        || (Desktop.searching(field.field) && Desktop.sendButton(near: field.field) == nil)
    {
      // An address or a search the user didn't just dictate isn't a message.
      throw Problem("I don’t see a message to send. Click into it first, then say “send it”.")
    }
    if let expecting, expecting != (field.text.isEmpty ? Proposal.empty : field.text) {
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
    switch work.first {
    case .yes, .goes: work.removeFirst()
    default: break
    }
    await perform(.command(lastSaid, done: []))
  }
  /// Something typed may still be running. False when they stopped it meanwhile.
  private func isDone() async -> Bool {
    let before = stops
    while busy { try? await Task.sleep(for: .milliseconds(60)) }
    return before == stops
  }
  private func perform(_ event: Heard) async {
    switch event {
    case .early(let steps):
      guard await isDone() else { return earlyLost = true }
      dismissReview()
      await start(steps)
      earlyFailed = failed || proposal != nil
    case .command(let text, let done):
      defer { (earlyFailed, earlyLost) = (false, false) }
      // The first step failed and said why. The rest depended on it, unless the brain can help.
      let stuck = earlyFailed && failed && canThink
      // Said while another one was running. When that one fails, nobody could read why before this one begins.
      let runs = busy
      guard !earlyFailed || stuck, await isDone() else { return }
      let reason = runs && failed && !earlyFailed ? shown : ""
      dismissReview()
      prompt = text
      submit(done: stuck || earlyLost ? [] : done, spoken: true)
      if !reason.isEmpty { say(aside: reason, isNews: true) }
      await job?.value
    case .write(let steps, let field):
      defer { earlyFailed = false }
      guard await isDone() else {
        // There is no box for the words that follow.
        lostBox = true
        return
      }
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
    case .yes(let yes):
      // “Write to Maya that I’m late, send it.” The first half didn't work, so whatever is in front now isn't what they meant.
      if yes == .send, proposal == nil, failed, lostBox || lastDone > saidYes {
        return say(aside: "I didn’t send anything, because that didn’t work.", isReply: true)
      }
      await confirm(yes)
    case .goes:
      guard proposal == nil, !failed else { return }
      // Only what they just dictated goes, never something else that is in front by now.
      for _ in 0..<10 where !hasPrompt { try? await Task.sleep(for: .milliseconds(100)) }
      guard hasPrompt else {
        return say(aside: "Your prompt is written, but I couldn’t see it in front, so I didn’t send it. Go to it and say “send it”.", isReply: true)
      }
      await confirm(.send)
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
      if !typist.total.isEmpty {
        lastTyped = (typist.target.pid, typist.total.trimmingCharacters(in: .whitespaces))
      } else if work.first == .goes {
        // They took all of it back.
        work.removeFirst()
      }
      answered = false
      result = typist.summary
      status = "Ready on this Mac"
      expireCache()
    default: break
    }
  }
  private func start(_ steps: [Intent]) async {
    guard !steps.isEmpty else { return }
    leave(stopped: true)
    questions.moveOn()
    asker = ""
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
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(words, forType: .string)
    status += " I copied it, so press ⌘V somewhere else."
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
    let interrupted = busy, ran = works, during = risky
    dropReply()
    if busy { unlearn() }
    let chat = pursuit?.chat?.log.tail(1500, apart: "\n\n", tidy: true) ?? ""
    closeReply(chat.isEmpty ? during.map(Self.stopped) ?? "You stopped it." : chat)
    leave(stopped: true)
    questions.moveOn()
    stops += 1
    counting = false
    run = UUID()
    job?.cancel()
    job = nil
    watchdog?.cancel()
    watchdog = nil
    expiry?.cancel()
    if work.contains(where: { if case .early = $0 { true } else { false } }) { earlyLost = true }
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
    status = letGo(chat.isEmpty ? message : "Stopped the chat")
    // After a stop nothing begins by itself, also not after a restart.
    offered?.isHeld = true
    showStop(chat, ran: ran, during: during)
    usingImage = false
    Desktop.clear()
    // What the model here was writing for it broke off with the job. The model stays in memory.
    if interrupted { prepareModels() }
  }
}
