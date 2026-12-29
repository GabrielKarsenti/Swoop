import Foundation
import Policy

/// “Go on”, “yes”, “no”, “forget it” and “stop”, for what Swoop asked or is about to do.
@MainActor
extension Session {
  /// Everything that waits for a “go on”.
  var openQuestions: Set<Questions.About> {
    var all = Set<Questions.About>()
    if isHeld { all.insert(.hold) }
    if offered != nil { all.insert(.before) }
    if isQueueHeld, !queue.isEmpty { all.insert(.next) }
    if waiting.isPaused() { all.insert(.rest) }
    return all
  }
  /// What begins by itself in a moment.
  var soon: Questions.About? {
    if works { return nil }
    if resuming, let offered, offered.isHeld != true { return .before }
    return queue.isEmpty || isQueueHeld || waiting.isPaused() ? nil : .next
  }
  /// What Swoop waits for, and shows. A “go on” is for that.
  var waitsFor: Questions.About? {
    let soon = soon, about = questions.about(.goOn, open: openQuestions, soon: soon)
    return about == soon ? nil : about
  }
  func ask(_ about: Questions.About, isQuestion: Bool = true) {
    questions.ask(about, isQuestion: isQuestion)
    askedAt = ProcessInfo.processInfo.systemUptime
  }
  /// Takes note of what news or a reminder asks.
  func ask(in text: String) {
    questions.getCompany()
    asks.questions(in: text).forEach { ask($0) }
  }
  var asks: Asks { Asks(line: isQueueHeld ? queue : [], before: offered) }
  /// What still counts of a text. They may have answered a question in it meanwhile, in the window or on the phone.
  func current(_ text: String) -> String { asks.current(text) }
  /// The same for the screen, where only one question stands at a time.
  func visible(_ text: String) -> String { asks.current(text, about: waitsFor) }
  /// The question on the bar. It stays until it is settled, also next to a reminder and when the mic goes on and off.
  var openAsk: Questions.About? {
    guard !works, questions.isShown, let about = waitsFor else { return nil }
    return [.before, .next].contains(about) ? about : nil
  }
  /// A text and that question.
  func shows(_ text: String) -> String {
    let text = visible(text)
    return openAsk.map { asks.adding($0, to: text, isReading: answered && !failed && word == nil) } ?? text
  }
  /// What a short answer is about, or nil when it is about something else.
  func about(_ answer: ShortAnswer, spoken: Bool = false) -> Questions.About? {
    // “No” during “Sending in 3…” is about the message, whatever else is open, and so it is for a step that waits.
    if counting, answer != .goOn { return nil }
    if proposal != nil || isAsked, [.yes, .no, .later].contains(answer) { return nil }
    var open = openQuestions
    // The one from before can't begin in the middle of another.
    if works, pursuit != nil || proposal != nil || counting { open.remove(.before) }
    // With only Claude's question on the bar, “go ahead” is for that one too.
    if isAsked, !questions.isShown { open.subtract([.before, .next]) }
    // A while later, a “no” in the room is about something else.
    if spoken, soon == nil, [.yes, .no, .later, .stop].contains(answer), ProcessInfo.processInfo.systemUptime - askedAt > 120 { return nil }
    return questions.about(answer, open: open, soon: soon)
  }
  /// The answer on the screen ends with a question of its own, so a plain “yes” or “no” is for that one.
  private var isAsked: Bool {
    guard !works, answered, !failed, word == nil else { return false }
    return Asks.report(result).components(separatedBy: "\n\n").last?.contains("?") == true
  }
  /// “Stop” and “never mind” with nothing to stop answer what was asked just now.
  func stopIsNo(_ text: String = "Stop", spoken: Bool = false) -> Bool {
    !works && pumping == nil && !speaking && !Rules.stopsAll(text) && ShortAnswer(text).flatMap { about($0, spoken: spoken) } != nil
  }
  /// Typed or said to a step that waits for a yes. Claude hears it when it is Claude's step.
  func refuses(_ text: String) -> Bool {
    guard proposal != nil, !busy, pursuit == nil, let answer = ShortAnswer(text) else { return false }
    return [.no, .later, .forget].contains(answer)
  }
  /// “Forget it” in the middle of a request ends it, and so does a plain “no” while Claude isn't in it. In a chat, or after
  /// a question of Claude's, it is an answer to that. “Drop it” may be about something they drag.
  func givesUp(_ text: String) -> Bool {
    guard busy else { return false }
    if pursuit == nil, Self.isRefusal(text) { return true }
    return pursuit?.chat == nil && pursuit?.question == nil && ShortAnswer(text) == .forget && !Rules.normal(text).contains("drop")
  }
  /// The next in line may need what just ended, so it waits for a word. Adds that to the message.
  func andNext(_ message: String) -> String {
    guard !queue.isEmpty else { return message }
    isQueueHeld = true
    ask(.next)
    return asks.adding(.next, to: message)
  }
  /// After “stop” nothing may look as if it still went on, so the preview goes, and the bar shows the status. A chat is
  /// still for reading. When nothing ran, the report of what is done stays, and only an alarm goes. `during` is the step
  /// that sent or deleted something just then.
  func showStop(_ chat: String, ran: Bool, during: String?) {
    if !chat.isEmpty {
      (result, answered) = (chat, true)
    } else if let during {
      (result, answered) = (Self.stopped(during: during), true)
    } else if ran || !unread.isEmpty {
      (result, answered) = ("", false)
    }
    lasting = false
  }
  /// Nobody can tell whether it still happened.
  static func stopped(during step: String) -> String { "I was just doing this when you stopped me: " + step + ". Check whether it happened." }
  /// Adds the question that is still open.
  func andOpen(_ message: String) -> String {
    switch waitsFor {
    case .before:
      ask(.before)
      return "Everything else goes on. " + (offered?.story ?? "")
    case .next: return andNext("Everything else goes on.")
    default: return message
    }
  }
  /// One that was open before that one still is.
  func dropOffered() { offered = offered?.open?.first }
  /// Asks about what is still open from before, once nothing else is going on.
  func askLater() { if let offered { waiting.onNews?(offered.story, nil) } }
  /// The request from before waits for a word, also after another restart, and so does what came after it.
  func putOff() {
    offered?.isHeld = true
    if !queue.isEmpty { isQueueHeld = true }
    ask(.before, isQuestion: false)
  }
  /// Does what the words say, and says so. `about` is from the moment they were said.
  func settle(_ answer: ShortAnswer, _ about: Questions.About, runs: Bool) -> String? {
    /// “Pause everything” would keep it from beginning, and their “go on” is for that as well.
    func ends(_ message: String) -> String {
      guard waiting.isPaused(), onStanding?(.goOn) != nil else { return message + "." }
      return message + ", and with everything else."
    }
    switch (answer, about) {
    case (.goOn, .hold):
      isHeld = false
      return waiting.isPaused() ? "Going on with this one. Everything else still rests." : "Going on."
    case (.goOn, .rest):
      let said = onStanding?(.goOn)
      return runs ? said : said.map(andOpen)
    case (.goOn, .before), (.yes, .before):
      guard let old = offered else { return nil }
      let before = stops
      // After this answer, since this one has to be over first.
      Task {
        while works { try? await Task.sleep(for: .milliseconds(50)) }
        // They may have said it twice, dropped it or stopped everything meanwhile.
        guard offered == old, stops == before, !waiting.isPaused() else { return }
        // Why the one before it didn't work stays in view.
        let reason = failed ? shown : ""
        goOn(old)
        if !reason.isEmpty { say(aside: reason, isNews: true) }
      }
      return ends("Going on with " + Asks.name(old.words))
    case (.goOn, .next), (.yes, .next):
      isQueueHeld = false
      return ends("Going on with the next one")
    case (.no, .before), (.forget, .before), (.stop, .before):
      guard let old = offered else { return nil }
      dropOffered()
      let said = "Dropped " + Asks.name(old.words) + "."
      guard offered != nil else { return andNext(said) }
      ask(.before)
      return asks.adding(.before, to: said)
    case (.forget, .next):
      guard !queue.isEmpty else { return nil }
      return andNext("Dropped " + Asks.name(queue.removeFirst()) + ".")
    case (.later, .before):
      putOff()
      return "It stays here. Say “go on” when you want it, or “forget it”."
    case (.no, .next), (.later, .next):
      ask(.next, isQuestion: false)
      return "It stays in line. Say “go on” when you want it, or “forget it”."
    default: return nil
    }
  }
}
