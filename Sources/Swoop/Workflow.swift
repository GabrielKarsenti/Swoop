import AppKit
import Policy

@MainActor
extension Session {
  /// `done` holds steps that already ran while the user was still speaking.
  func submit(done: [Intent] = [], spoken: Bool = false) {
    let said = prompt.trimmingCharacters(in: .whitespacesAndNewlines), plain = Ear.called(said) ?? said
    // “After that, open Notes” with nothing before it is just a request.
    let text = Standing.next(plain) ?? plain
    guard !busy, proposal == nil, !text.isEmpty else { return }
    // “Stop” and “never mind” are a no to “Say “go on” or “forget it””, too. What is on the screen now counts for that.
    let about = ShortAnswer(text).flatMap { about($0, spoken: spoken) }
    if Rules.isStop(text), about == nil || Rules.stopsAll(text) {
      stop()
      if Rules.stopsAll(text) { halt() }
      return
    }
    // A single word soon after nobody answered a question about a password is that password. It isn't a request, and
    // it must not end up in the history.
    if let since = unanswered, ProcessInfo.processInfo.systemUptime - since < 1800, !text.contains(where: \.isWhitespace), about == nil {
      (unanswered, prompt, result, answered) = (nil, "", "", false)
      (failed, status) = (true, "I no longer wait for that password, so I didn’t keep what you just wrote. Ask for the whole thing again.")
      return
    }
    unanswered = nil
    if early != said { early = nil }
    leave()
    refresh()
    // A new picture means the request is about it, so the built-in rules don't guess.
    let pictured = attach()
    keep(text)
    records.add(.request, text, app: target?.name ?? "")
    replying = true
    if !pictured { recallImages() }
    if sealed { (sealed, earlier, missed) = (false, nil, nil) }
    reset(for: text, keepingSteps: !done.isEmpty)
    let feedback = done.isEmpty && !pictured ? Feedback.parse(text) : nil
    if feedback == nil { earlier = Earlier(text: text) }
    // Before this begins, since a “go on” depends on what is going on.
    let settled = done.isEmpty && text.count <= 4000 ? aside(text, for: about) : nil
    let id = begin("Working locally…")
    job = Task {
      do {
        try check(id)
        guard text.count <= 4000 else { throw Problem("Use at most 4,000 characters.") }
        var text = text
        if let settled {
          result = settled
          answered = Asks.report(settled).count > 90
          goal = ""
          end("Done")
          return
        }
        if done.isEmpty, Conversation.ends(text) {
          (conversation, lastProject) = (Conversation(), nil)
          result = "Okay, we start fresh."
          goal = ""
          end("Done")
          return
        }
        if done.isEmpty, let wish = AwakeWish.parse(text), let onAwake {
          if case .open = wish { onYield?() }
          result = try await onAwake(wish)
          end("Done")
          return
        }
        // “On my PC, open Notepad.” Its own Swoop decides what that means and what it may do there.
        if !pictured, let onElsewhere, let elsewhere = Elsewhere(text, computers: others?() ?? []) {
          result = try await onElsewhere(elsewhere) { self.status = $0 }
          try check(id)
          answered = Asks.report(result).count > 90
          goal = ""
          end("Done")
          return
        }
        if done.isEmpty, let later = Later.parse(text) {
          sequence = [.later(later)]
          try await advance(id)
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
          conversation.mentions(lastProject)
        {
          sequence = [.insight(.project(lastProject, .folder))]
          try await advance(id)
          return
        }
        if mode == .auto, done.isEmpty, !live, !share,
          let insight = Insight.parse(text, in: mind.vault, front: target?.bundle), isMine(insight)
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
          if canThink, !live, !share {
            // The answer to what Swoop just asked, or something only the conversation explains.
            sequence = done.isEmpty && conversation.isActive() && (conversation.asks() && !spoken || sequence.contains(where: Self.pointsBack)) ? [.pursue(text)] : thoughtful(sequence, text)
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
  private static func pointsBack(_ step: Intent) -> Bool {
    switch step {
    case .app(let name), .press(let name): return Conversation.pointsBack(name)
    default: return false
    }
  }
  /// Nothing of the request before this one carries over.
  func reset(for text: String, keepingSteps: Bool = false) {
    showed = (result, answered, questions)
    overheard = false
    result = ""
    answered = false
    lasting = false
    question = text
    asker = ""
    Desktop.clear()
    if !keepingSteps { completed = [] }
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
    (weighty, isRepeat, risky, began) = (false, false, nil, Date())
    (isHeld, strayed, theirs, resumes) = (false, false, nil, false)
  }
  /// Goes on with what Swoop was in the middle of when it closed. The steps that are done stay done.
  func goOn(_ old: Unfinished) {
    guard !busy, proposal == nil else { return }
    offered = old.open?.first
    // A “no” from now on is about this one, and not about what else was asked.
    questions.getCompany()
    defer { askLater() }
    // What was in line after it goes on as well, unless Swoop asked about that on its own.
    if !questions.asked(.next) { isQueueHeld = false }
    guard !old.words.isEmpty else { return }
    // For a timer or a watched window they said it long before, and it still counts for no more than that.
    early = old.isEarly == true ? old.words.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    guard !old.done.isEmpty || old.risky != nil || old.isChat else {
      prompt = old.words
      submit()
      return
    }
    if sealed { (sealed, missed) = (false, nil) }
    refresh()
    reset(for: old.words)
    (completed, began, weighty, isRepeat) = (old.done, old.began, old.isWeighty, old.isWeighty || old.risky != nil || old.isChat)
    sentOnRequest = old.sent
    earlier = Earlier(text: old.words)
    let id = begin("Going on where I was…")
    job = Task {
      do {
        if let rest = old.rest {
          // The same steps as before. Claude might take “open mail” for a website.
          sequence = rest
        } else {
          for _ in 0..<50 where !canThink { try await Task.sleep(for: .milliseconds(200)) }
          guard canThink else { throw Problem("I need Claude, ChatGPT or this Mac’s own model to go on in the middle of “" + old.words.prefix(80) + "”. Ask again when it’s there.") }
          sequence = [.pursue(old.words)]
          resumes = true
        }
        try await advance(id)
      } catch { fail(error, id) }
    }
  }
  /// Whether Swoop itself knows that. “Find the post about boats” may also mean one on a website.
  private func isMine(_ insight: Insight) -> Bool {
    guard case .saved(let ask) = insight else { return true }
    return ask.isSure || hasSaved?(ask) ?? false
  }
  /// Words about what Swoop does, and not something to do in an app. They never touch the request that
  /// is running, also when that is another app's. Nil when it is a request like any other.
  func aside(_ text: String, spoken: Bool = false) -> String? { aside(text, for: ShortAnswer(text).flatMap { about($0, spoken: spoken) }) }
  /// `about` is the question it answers.
  private func aside(_ text: String, for about: Questions.About?) -> String? {
    let words = Rules.normal(text)
    let runs = works
    let answer = ShortAnswer(text), soon = soon
    // Whatever they said, the last question isn't the newest thing any more. A timer only takes it from the screen for a while.
    if early != nil, !runs { questions.getCompany() } else { questions.moveOn() }
    if let answer {
      if runs, !isHeld {
        // Claude asked something, so these are for Claude.
        if pursuit?.question != nil { return nil }
        if !busy, let step = proposal, answer == .goOn || answer == .yes { return "This waits for your yes. Say “" + (step.yes ?? .act).words + "”, or “stop” to leave it." }
      }
      // “Forget it” in the middle of a request is about that one. And a “yes” from a timer, said long before, is none.
      if let about, !(runs && answer == .forget), early == nil || answer != .yes, let said = settle(answer, about, runs: runs) { return said }
    }
    // “One minute” answers Claude's “For how long?”, and “wait” its “Now, or wait until tomorrow?”.
    let isReply = runs && pursuit?.question != nil && (words.contains("one ") || ShortAnswer.waits.contains(words))
    if !isReply, ShortAnswer.holds.contains(words) || ShortAnswer.waits.contains(words) && !counting && !chatting {
      if runs {
        isHeld = true
        ask(.hold, isQuestion: false)
        return "Paused. Say “go on” when I should."
      }
      if soon == .before {
        putOff()
        return "I’ll wait with that. Say “go on” when I should."
      }
      if !queue.isEmpty, !isQueueHeld {
        isQueueHeld = true
        ask(.next, isQuestion: false)
        return "I’ll wait with the next one. Say “go on” when I should."
      }
    }
    if !queue.isEmpty, ["clear the queue", "empty the queue"].contains(words) || isQueueHeld && ["forget them", "drop them", "forget all of them", "drop all of them"].contains(words) {
      queue = []
      return "Dropped what was next."
    }
    // Words said long before, for a timer or a watched window, never let it say yes for them. They may end that.
    if let wish = Standing.parse(text), early == nil || !wish.approves {
      var said = [String]()
      // “Stop watching ChatGPT” may mean its window as well.
      if case .end(_, alerts: true) = wish, let about = Later.ending(text), let ended = waiting.end(about: about) { said.append(ended) }
      // Swoop has a switch with the same name for its own steps, and off means off for both.
      if case .end(nil, _) = wish, words.range(of: #"\bauto(?:matic(?:ally)?)?(?:\b|approv)"#, options: .regularExpression) != nil, let ended = onSetting?(.approve, false) { said.append(ended) }
      if let done = onStanding?(wish) { said.insert(wish == .goOn && !runs ? andOpen(done) : done, at: 0) }
      // “Don't accept anything” takes back what the running request may accept, too.
      if !said.isEmpty, runs, pursuit != nil, case .end(nil, _) = wish, !Asked.read(ownWords).times.isEmpty { steering.append(text) }
      if !said.isEmpty { return said.joined(separator: " ") }
      // Nothing of the kind is set up. During a request the words are for that one.
      if !runs, case .end(let askers, let alerts) = wish {
        guard let askers else { return "I don’t say yes for anyone, so every question comes to you." }
        let names = Standing.list(askers.map(\.title))
        return alerts ? "I wasn’t watching " + names + "." : "I don’t say yes for " + names + ", so everything " + (askers.count == 1 ? "it asks" : "they ask") + " comes to you."
      }
    }
    if let about = Later.ending(text), let said = waiting.end(about: about) { return said }
    if let wish = Later.cancels(text), let said = waiting.cancel(wish) { return said }
    // During a request the words may be for that one.
    if !runs, Later.isForSwoop(text) {
      return waiting.isEmpty ? "I’m not watching anything, and no reminder is set." : "Nothing I watch or remind you of is about that. Say “what are you doing?” for all of it."
    }
    // “When you’re done, send it” means what this request makes. By the time it is over, something else may be in front.
    if runs, let next = Standing.next(text), !Later.vague(next) {
      guard queue.count < 20 else { return "There are already 20 things in line." }
      queue.append(next)
      return isQueueHeld ? "It’s in line, and all of them wait for your “go on”: " + next : Asks.comes(next, behind: queue.count - 1)
    }
    return nil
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
    // Claude heard everything they said for it, and has its own way to send.
    var chased = false
    while !sequence.isEmpty {
      try check(id)
      guard completed.count < (pursuit == nil ? Router.limit : FullAccess.isOn ? 1000 : 200) || chatting else {
        throw Problem("Stopped after \(completed.count) steps.")
      }
      refresh()
      let next = sequence[0]
      var chasing: String?
      if case .pursue(let text) = next { chasing = text }
      if chasing == nil, strayed { try await comeBack(id) }
      let current = target
      guard chasing != nil || current?.pid == expectedPID else {
        throw Problem("Active app changed. Sequence stopped.")
      }
      sequence.removeFirst()
      let request: Proposal?
      do {
        if let chasing {
          request = try await pursue(chasing, id: id)
          chased = true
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
      guard var request else { continue }
      if pursuit != nil { sequence = [next] }
      if case .plan = next, completed.count + 1 < Router.limit { sequence.append(next) }
      vet(&request)
      // Not for a timer, a watched window, another app or a plan of the brain, whatever is turned on.
      if pursuit != nil || early != nil || visit != nil, request.answersClaude {
        guard pursuit != nil else { throw Problem("Claude is asking you something, and only you answer that. Say or press it while it’s open.") }
        pursuit?.failed(request.title, "Claude asks the user something here, and only the user may answer it. Don’t press, type or send anything in this window. Tell them it waits for them.")
        continue
      }
      if FullAccess.isOn {
        try await doFreely(request, next, id: id)
        continue
      }
      // With questions turned off, only the user's own “not yet” or “tomorrow” still holds a step.
      let words = ownWords
      // And only their own words let something through that macOS itself asks about.
      let lets = request.lets
      let isAsked = !lets || Asked.answers(words, request.answer, window: request.asked, done: didOnRequest, early: early)
      if lets, !isAsked || request.answer != nil { request.showsPrompt() }
      // After a restart nobody knows for sure what went out, so it asks before it does something like that again.
      let free = isAsked && Access.allows(.freely) && !Consent.waits(words) && !isRepeat
      var disposition = request.decision.disposition(autoApprove: free || autoApprove && !request.guess)
      if request.yes != nil, disposition != .blocked {
        // The user asked Swoop to hold this chat, which covers the messages in it.
        disposition = request.agreed && !lets && autoApprove && visit == nil ? .run(approved: true) : .review
        if disposition == .review, free || (autoApprove && !isRepeat && (lets ? isAsked : preapproved(request))) {
          let again = didOnRequest.last.map { $0.deed == request.deed } ?? false
          let before = (sentOnRequest, didOnRequest)
          tally(request)
          Desktop.acted = true
          defer { if !Desktop.acted { (sentOnRequest, didOnRequest) = before } }
          do {
            // The box is read again, so what is shown is what goes.
            try await deliver(
              request.action == .send && !request.boxless ? try await letter(id, expecting: nil) : request, brief: again, id: id)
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
      case .blocked:
        try goAround(request, next)
        continue
      case .review: return review(request)
      case .run(let approved):
        do { try await attempt(request, approved: approved, id: id) } catch is Detour { again(next) }
      }
    }
    if overheard {
      // Carry on as if nothing was said. An answer being read stays up.
      overheard = false
      (result, answered) = (showed.result, showed.answered)
      // The question stays as well. A plain “yes” may be for whoever they talk to, so only “go on” counts from now on.
      var same = showed.questions
      same.moveOn()
      if questions == same {
        questions = showed.questions
        questions.getCompany()
      }
      earlier = nil
      goal = ""
      closeReply("Nothing. It didn’t sound like it was meant for me.")
      end("Ready on this Mac")
      return
    }
    // “Write a prompt that says … and send it”, typed in the bar.
    if !chased, pursuit == nil, autoApprove || visit != nil, sentOnRequest == 0, !isRepeat, completed.last?.hasPrefix("Type in") == true,
      Consent.sendsTyped(goal)
    {
      try await arrived()
      let step = try await letter(id, expecting: nil)
      // An app the person trusts asked for it in the same words.
      let trusts = visit != nil && Visitor.isTrusted && Access.allows(.freely)
      guard FullAccess.isOn || trusts || Consent.read(ownWords).covers(nil) else { return review(step) }
      sentOnRequest = 1
      try await deliver(step, id: id)
      try await advance(id)
      return
    }
    if result.isEmpty && !completed.isEmpty { result = completed.joined(separator: " · ") }
    earlier?.outcome = completed.isEmpty ? "Answered" : completed.joined(separator: ", ")
    let isOurs = visit == nil
    if isOurs { await improve() }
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
    if !goal.isEmpty, isOurs {
      // Private text read on this Mac is never repeated here.
      let hides = sealed || !Unfinished.mayKeep(goal)
      conversation.add(hides ? "Something with a password" : goal, did: completed, answer: hides || !shareable ? "" : result)
    }
    shareable = false
    if sealed { (sealed, earlier, missed) = (false, nil, nil) }
    if share {
      share = false
      singleWindow = nil
    }
    if !completed.isEmpty { recentQA = "" }
    if held, isOurs, completed.contains(where: { $0.hasPrefix("Type in") }), !result.contains("send it") {
      result += (result.isEmpty ? "" : "\n\n") + "It’s written and waiting for you. Say or type “send it” when it should go."
      answered = true
    }
    expectedWindow = nil
    goal = ""
    end(completed.isEmpty ? "Ready on this Mac" : completed.count == 1 ? "Finished" : "Finished · \(completed.count) steps")
    if !completed.isEmpty, isOurs { portrayLater() }
  }
  /// One way that doesn't work isn't the end of the request. The brain tries the next one.
  func goAround(_ request: Proposal, _ next: Intent) throws {
    let why = Problem("That control can’t be used this way. Use its place in the picture, a key or a menu.", gap: true)
    if let pursuit {
      pursuit.failed(request.title, why.message)
    } else if escalates(why, next) {
      unlearn()
      sequence = [.pursue(goal)]
    } else {
      throw Problem("I couldn’t do “" + request.title + "” here. Try saying it another way.", gap: true)
    }
  }
  /// The same step again, for the screen as it is now.
  func again(_ next: Intent) {
    if case .plan = next, sequence.last == next { return }
    sequence.insert(next, at: 0)
  }
  /// Wait until the app that was opened is in front. One that starts for the first time takes a second or two, and
  /// a question of macOS's stays in front until the app is asked for again.
  private func arrive(_ pid: pid_t, _ id: UUID) async throws {
    for n in 1...30 {
      try check(id)
      guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
        NSWorkspace.shared.frontmostApplication?.processIdentifier != pid
      else { return }
      if n % 10 == 0, app.isFinishedLaunching, let url = app.bundleURL { try? await Desktop.reopen(url) }
      try await Task.sleep(for: .milliseconds(100))
    }
  }
  func tally(_ request: Proposal) {
    if let deed = request.deed, ![.send, .post, .submit].contains(deed) {
      didOnRequest.append(Asked.Done(deed, request.label ?? request.title, dialog: request.dialog))
    } else {
      sentOnRequest += 1
    }
  }
  /// They asked for a draft, or to see it first.
  private var held: Bool { FullAccess.isOn ? Consent.keepsBack(goal) : Consent.read(goal).verdict == .hold }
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
    guard var pending = proposal, !busy else { return }
    // It is as old as this yes, however long they had it paused.
    pending.created = ProcessInfo.processInfo.systemUptime
    let step = pending
    expiry?.cancel()
    proposal = nil
    isHeld = false
    let id = begin("Running approved step…")
    job = Task {
      do {
        try check(id)
        if try await waitForThem(id) { try await comeBack(id) }
        try await attempt(step, approved: true, id: id)
        try await advance(id)
      } catch { fail(error, id) }
    }
  }
  /// While the brain is working, a step that fails is something to work around.
  func attempt(_ request: Proposal, approved: Bool, id: UUID) async throws {
    do { try await execute(request, approved: approved, id: id) } catch let detour as Detour {
      try check(id)
      Desktop.acted = false
      if case .said = detour {
        pursuit?.overtaken(request.title)
      } else if let pursuit {
        pursuit.postponed(request.title)
      } else {
        throw detour
      }
    } catch let error as Problem {
      try check(id)
      guard let pursuit else { throw error }
      pursuit.failed(request.title, error.message)
    }
  }
  private func execute(_ first: Proposal, approved: Bool, id: UUID) async throws {
    try check(id)
    guard !first.expired else { throw Problem("Approval expired. Ask again.") }
    // The person comes first. After a wait another app may be in front, and a step never lands in the wrong one.
    try await letThemType(id, first)
    var request = first
    request.created = ProcessInfo.processInfo.systemUptime
    if let state = request.state {
      guard state.target.valid, state.target.behind || (expectedPID == state.target.pid && target?.pid == expectedPID)
      else {
        throw Problem("App changed. Ask again.")
      }
    }
    stepping = true
    defer { stepping = false }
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
    case .open, .dictate, .key, .click, .mouse, .pick, .send, .reveal: onYield?()
    default: break
    }
    if request.yes != nil {
      (weighty, risky) = (true, request.title)
      onBookmark()
    }
    defer { risky = nil }
    var outcome = try await runStep(request, approved)
    try check(id)
    let own = request.state?.target.behind == true ? nil : outcome.nextPID ?? request.state?.target.pid
    if let own { pursuit?.home = own }
    // They began to talk while this step ran, and it put another app in front.
    if let said = request.said, let state = request.state, !state.target.asks {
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
    if let saved = request.saved, let box = request.box, let state = request.state {
      outcome = try await fill(saved, in: box, state)
    } else if case .dictate = request.action, let box = request.box, let state = request.state {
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
      if let pid = outcome.nextPID { try await arrive(pid, id) }
      try check(id)
      refresh()
    } else if !sequence.isEmpty {
      try await Task.sleep(for: .milliseconds(outcome.nextPID == nil ? 160 : 300))
      try check(id)
      refresh()
      guard strayed || target?.pid == expectedPID else {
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
    if did == .other || request.yes != nil || request.state?.target.asks == true { pursuit.trail = nil } else { pursuit.trail?.append(did) }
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
    risky = nil
    onBookmark()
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
    if visit != nil, let why = Visitor.refuses(intent) { throw Problem(why) }
    switch intent {
    case .app(let name):
      // Swoop itself is a window here, not an app to look for.
      if let page = Hub.parse("open " + Rules.normal(name)) { return try recall(.hub(page), current: current) }
      let found = await Task.detached {
        let apps = AppInventory.installed()
        return AppChoice.asked(name, in: apps)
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
    guard let current else { throw Problem("No window is in front. Click the one you mean, then ask again.") }
    guard !current.asks || Access.allows(.prompts) else {
      throw Problem("That’s macOS asking. Press it yourself, or on your iPhone with the hand button. To let me do it, turn on “Answer macOS’s own pop-ups” under Access in my menu.")
    }
    guard current.valid else { throw Problem("Another window came to the front. Ask again.") }
    guard current.eligible else { throw Problem("Access doesn’t let me work in " + current.name + " yet. You can change that in Swoop’s menu under Access.") }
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
    case .password(let name): return try await saved(name, in: current, id: id)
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
