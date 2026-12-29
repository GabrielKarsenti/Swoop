import Foundation

/// What a stretch of speech means while the microphone stays on.
public enum Heard: Equatable, Sendable {
  /// Harmless first steps that can run while the user is still talking.
  case early([Intent])
  /// Run these steps, find the box, then type everything that follows.
  case write([Intent], field: String?)
  case text(String)
  /// The end of the sentence showed what was really said. Take back this many characters and
  /// type the right words.
  case fix(Int, String)
  /// The user paused. “Scratch that” removes text back to the previous pause.
  case pause
  /// It has been quiet for a while, so the thought is complete and can go in the box.
  case settle
  case scratch, tidy
  case doneTyping
  /// The prompt that was dictated is complete, so it goes to the AI. Nobody has to say “send it”.
  case goes
  /// A finished request. `done` lists the steps that already ran.
  case command(String, done: [Intent])
  case stop
  /// “Stop everything”: what goes on next to the request rests as well.
  case halt
  /// Turn the microphone off.
  case sleep
  /// “Send it” or “delete it”.
  case yes(Assent)
  /// Talk that wasn't meant for Swoop.
  case ignored(String)
}

/// Safe steps heard so far, in order. Each runs once, as soon as the next step begins.
public struct Ahead: Equatable, Sendable {
  public private(set) var done = [Intent]()
  private var candidate = [Intent]()
  private var since = 0.0
  public init() {}
  private static func harmless(_ step: Intent) -> Bool {
    switch step {
    case .app(let name): return name.split(separator: " ").count <= 4
    case .action(let action):
      if case .open = action { return true }
      return Rules.simpleActions.contains(action)
    default: return false
    }
  }
  /// `opens` also lets apps open early. Without it only scrolling and window moves do.
  public mutating func observe(_ partial: String, at seconds: Double, opens: Bool = true)
    -> [Intent]
  {
    let words = Set(Rules.normal(partial).components(separatedBy: " "))
    guard words.isDisjoint(with: ["no", "wait", "stop", "cancel", "instead", "never", "actually"])
    else { return [] }
    let steps = Array(
      Router.finished(partial).prefix {
        guard Self.harmless($0) else { return false }
        if opens { return true }
        if case .action(let action) = $0 { return Rules.simpleActions.contains(action) }
        return false
      })
    guard steps.count > done.count, Array(steps.prefix(done.count)) == done else { return [] }
    if steps != candidate {
      candidate = steps
      since = seconds
      return []
    }
    guard seconds - since >= 0.15 else { return [] }
    let fresh = Array(steps.dropFirst(done.count))
    done = steps
    return fresh
  }
  public func remaining(in steps: [Intent]) throws -> [Intent] {
    try Self.remaining(in: steps, after: done)
  }
  public static func remaining(in steps: [Intent], after done: [Intent]) throws -> [Intent] {
    guard !done.isEmpty else { return steps }
    guard Array(steps.prefix(done.count)) == done else {
      throw RoutingError("The first step ran. Speech changed, so I stopped.")
    }
    return Array(steps.dropFirst(done.count))
  }
}

/// Follows continuous speech. It holds no audio and touches no app, so it can be tested
/// one word at a time.
public struct Ear: Sendable {
  /// How much may happen before the user stops talking.
  public enum Eager: Sendable { case none, simple, opens }
  public private(set) var typing = false
  private let eager: Eager
  /// Whether a name is an app or site, so “open Chrome” still works while typing.
  private let known: @Sendable (String) -> Bool
  private var ahead = Ahead()
  private var words = WordStream()
  private var scribe = Scribe()
  /// The writer as it was when this utterance began, and what this utterance typed.
  private var origin = Scribe()
  private var typed = ""
  /// Words at the start of this utterance that are not part of the text.
  private var skip = 0
  private var wrote = false
  /// What is being typed is a prompt, and they didn't say to keep it.
  private var goes = false
  private var anything = false
  private var braked = false
  private var halted = false
  /// Something was running when that stop was heard, so it was about that.
  private var brakedWork = false
  /// Since when nothing but a stop was heard.
  private var halts: Double?
  /// A request is running, so “type my name there too” is about that one and doesn't start a dictation.
  public var isBusy = false
  /// There is something to stop. “Stop recording” with nothing running is a request.
  public var isWorking = false
  /// “Sending in 3…” is on the screen, so the first “stop” counts at once.
  public var isUrgent = false
  /// Short words that are for Swoop at this moment, the way `Rules.normal` writes them. At other times a “no” is
  /// mostly room noise.
  public var expected = Set<String>()
  /// A step before the text failed, so the whole sentence is one request.
  private var handed = false
  /// The first request after the button is pressed is always meant for Swoop.
  private var first = true { didSet { if !first { isNew = false } } }
  /// Nothing was said since the mic went on. That sentence counts however long it takes.
  private var isNew = true
  /// Something Swoop wrote is in the box in front, and hasn't gone yet.
  public var hasDraft = false

  public init(
    eager: Eager = .opens, known: @escaping @Sendable (String) -> Bool = { _ in false }
  ) {
    self.eager = eager
    self.known = known
  }

  private static let finish: Set<String> = [
    "stop", "stop typing", "stop writing", "stop dictating", "stop dictation", "end dictation",
    "done typing", "done writing", "finish typing", "end prompt", "end the prompt", "that's it",
    "that's all", "i'm done", "i'm done typing", "all done", "done",
  ]
  private static let tail: [[String]] = [
    ["stop", "typing"], ["stop", "writing"], ["stop", "dictating"], ["stop", "dictation"],
    ["end", "dictation"], ["done", "typing"], ["done", "writing"], ["end", "prompt"],
  ]
  private static let scratches: Set<String> = [
    "scratch that", "delete that", "undo that", "remove that", "erase that", "take that out",
  ]
  private static let tidies: Set<String> = [
    "clean that up", "clean it up", "tidy that up", "tidy it up", "fix the punctuation",
    "fix punctuation", "polish that", "polish it",
  ]
  private static let sends: Set<String> = [
    "send", "send it", "send that", "send the prompt", "send the message", "press enter",
    "press return", "hit enter", "hit send", "press send", "submit", "submit it",
    "yes send it", "go ahead and send it", "okay send it", "ok send it", "yes send", "please send it",
  ]
  private static let deletes: Set<String> = [
    "delete it", "yes delete it", "go ahead and delete it", "trash it", "yes delete that",
  ]
  /// Yes to anything else that is waiting, such as a purchase or an install.
  private static let acts: Set<String> = [
    "do it", "yes do it", "ok do it", "okay do it", "please do it", "just do it", "go ahead", "yes go ahead",
    "ok go ahead", "okay go ahead", "go ahead and do it", "yes go ahead and do it", "go for it", "approve", "approve it",
    "yes approve it", "approved", "i approve", "confirm", "confirm it", "yes confirm", "yes confirm it",
    "buy it", "yes buy it", "go ahead and buy it", "pay it", "yes pay it", "go ahead and pay it", "install it",
    "yes install it", "accept it", "yes accept it", "allow it", "yes allow it", "run it", "yes run it",
  ]
  private static func assent(_ phrase: String) -> Assent? {
    sends.contains(phrase) || phrase.range(of: Dictation.sendsPrompt, options: .regularExpression) != nil
      ? .send : deletes.contains(phrase) ? .delete : acts.contains(phrase) ? .act : nil
  }
  /// The same words, typed in the bar. Nil is something else.
  public static func confirms(_ text: String) -> Assent? {
    assent(text.split(whereSeparator: \.isWhitespace).map { Dictation.plain(String($0)) }.joined(separator: " "))
  }
  /// Room noise often comes out as one of these.
  private static let murmurs: Set<String> = [
    "yeah", "mm", "mhm", "mmhmm", "hmm", "uh", "um", "uhhuh", "oh", "ah", "huh", "you", "okay", "ok",
    "yep", "so", "right", "no", "yes", "bye", "thank you", "thanks", "the", "a", "i", "and", "it",
  ]
  private static let sleeps: Set<String> = [
    "stop listening", "turn off the mic", "turn off the microphone", "turn the mic off",
    "turn off mic", "mic off", "microphone off", "go to sleep", "stop the mic", "mute the mic",
    "turn yourself off", "that's all swoop", "goodbye swoop",
    // “off” is easily heard as “on”, and the mic is already on.
    "turn on the mic", "turn on the microphone", "turn on mic", "turn the mic on",
  ]
  private static let phrases = finish.union(scratches).union(tidies).union(sends).union(sleeps)
  private static let moves = [["open"], ["switch", "to"], ["go", "to"], ["launch"], ["go", "back", "to"]]

  private static let leadIns: Set<String> = Filler.hesitations.union([
    "okay", "ok", "now", "and", "then", "so", "alright", "please", "like",
  ])

  private static func leading(_ plain: [String]) -> Int {
    plain.prefix { leadIns.contains($0) }.count
  }

  /// “Go to Claude” or “open Gmail and start a new email”: a move to something Swoop knows.
  private func move(_ body: [String]) -> String? {
    let rest = Array(body.dropFirst(Self.leading(body.map(Dictation.plain))))
    let plain = rest.map(Dictation.plain)
    for move in Self.moves where plain.starts(with: move) && plain.count > move.count {
      let command = Spoken.fix(rest.joined(separator: " "))
      let name = command.split(separator: " ").dropFirst(move.count).map(String.init)
      let end = name.firstIndex { ["and", "then"].contains(Dictation.plain($0)) } ?? name.count
      if known(name[..<end].joined(separator: " ")) { return command }
    }
    return nil
  }

  /// Whether these words are, or may still become, a move.
  private static func mayMove(_ plain: [String]) -> Bool {
    let rest = Array(plain.dropFirst(leading(plain)))
    return rest.isEmpty
      || moves.contains { move in
        rest.count <= move.count + 3
          && zip(move, rest).enumerated().allSatisfy { n, pair in
            // The newest word may still be growing.
            n == rest.count - 1 ? pair.0.hasPrefix(pair.1) : pair.0 == pair.1
          }
      }
  }

  /// Where a new sentence starts that could be a command: “… the report. Go to Claude.”
  private static func turn(_ body: [String], where fits: ([String]) -> Bool) -> Int? {
    body.indices.dropFirst().first { i in
      body[i - 1].last.map { ".!?".contains($0) } == true && fits(Array(body[i...]))
    }
  }

  /// “Swoop, scroll down” is a command. “Swoop should be faster” is a sentence.
  private static func instructs(_ text: String) -> Bool {
    guard let steps = try? Router.route(text, spoken: true) else { return false }
    return !steps.contains { if case .question = $0 { return true } else { return false } }
  }

  /// Whether “scratch that” stands on its own here, and isn't part of the text.
  private static func scratched(at i: Int, _ body: [String], _ plain: [String]) -> Bool {
    guard i + 1 < body.count, scratches.contains(plain[i] + " " + plain[i + 1]) else { return false }
    func ends(_ word: String) -> Bool { word.last.map { ".,!?;".contains($0) } ?? false }
    return (i == 0 || ends(body[i - 1])) && (i + 2 == body.count || ends(body[i + 1]))
  }
  /// “The door is blue. Scratch that. The door is red.” in one breath leaves the last part.
  private static func withoutScratched(_ words: [String]) -> [String] {
    var body = words
    while let i = body.indices.dropFirst().first(where: { scratched(at: $0, body, body.map(Dictation.plain)) }) {
      let start = body[..<(i - 1)].lastIndex { $0.last.map { ".!?".contains($0) } ?? false }.map { $0 + 1 } ?? 0
      body.removeSubrange(start..<(i + 2))
    }
    return body
  }

  /// Every chunk repeats the whole utterance so far.
  public mutating func hear(_ transcript: String, at seconds: Double, ended: Bool) -> [Heard] {
    // “Swoop, send it” is “send it”, and there is no doubt who that is for. In a text it is one of its words.
    let told = typing ? nil : Self.called(transcript), transcript = told ?? transcript
    if told != nil { first = true }
    let raw = transcript.split(whereSeparator: \.isWhitespace).map(String.init)
    var events = [Heard]()
    if handed, !Rules.isStop(transcript) {
      events = ended && !raw.isEmpty ? [.command(transcript, done: [])] : []
    } else if typing {
      events = type(raw, ended: ended)
    } else {
      events = command(raw, transcript, seconds, ended)
    }
    if ended {
      handed = false
      reset()
    }
    return events
  }
  private mutating func reset() {
    ahead = Ahead()
    words = WordStream()
    skip = 0
    wrote = false
    braked = false
    halted = false
    brakedWork = false
    halts = nil
    origin = scribe
    typed = ""
  }
  /// What they want when it begins with “Swoop, …”. Nil when it doesn't, or when it is about Swoop: “Swoop should be
  /// faster”.
  public static func called(_ text: String) -> String? {
    let about = "is|isn|was|wasn|has|hasn|had|should|shouldn|can|could|couldn|does|doesn|did|didn|will|won|would|wouldn|needs?|seems?|looks?|keeps|never|always|works?|working|worked|stopped|crashed|quit|says?|said|got|gets|goes|went|thinks?|thought|may|might|must|are|were|be|on|in|for|to|with|from|and|or|app|itself|s"
    guard let found = text.range(of: #"^\W*(?:(?:hey|hi|ok|okay|yo),? +)?swoop(?:[,.!:…–—-]+ *|(?= ) +(?!(?:"# + about + #")\b))(?=\w)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
    return String(text[found.upperBound...])
  }
  /// Typing stopped for another reason, such as the user switching apps.
  public mutating func endTyping() { typing = false }
  /// A prompt with its words, which goes as soon as they are done talking.
  public var hasPrompt: Bool { typing && goes && anything }
  /// The mic went off, so the text is complete.
  public mutating func close() -> [Heard] { typing ? finished() : [] }
  /// The text is complete. A prompt goes then, before anything else that was asked for.
  private mutating func finished(sends: Bool = true) -> [Heard] {
    typing = false
    defer { goes = false }
    return sends && goes && anything ? [.doneTyping, .goes] : [.doneTyping]
  }
  /// “Start a new session and write …” got stuck at the session. Trying again with every word
  /// can't help, so wait for the whole sentence and pass it on.
  public mutating func handOver() {
    typing = false
    handed = true
  }
  /// The user is in the middle of something with Swoop, so the next words are for it too.
  public mutating func attend() { first = true }
  /// Nothing followed. From now on something short has to be meant for Swoop again.
  public mutating func rest() { if !isNew { first = false } }
  /// A box is ready, so the next words are text.
  public mutating func startTyping(prompt: Bool = false) {
    typing = true
    goes = prompt
    handed = false
    anything = false
    scribe = Scribe()
    reset()
  }

  /// What “stop …” can end next to the request. For these the whole sentence decides.
  private static let others = [
    "watching", "waiting", "looking", "checking", "telling", "reminding", "letting", "keeping", "alerting", "notifying", "monitoring", "observing", "approving", "allowing", "accepting", "confirming", "auto", "automatic", "automatically", "autoapproving",
    "saying", "answering", "listening", "the", "my", "your", "all", "timer", "timers", "reminder", "reminders", "alarm", "alarms", "watch", "watches", "everything",
  ]
  /// “Stop the task” ends the request too, and “stop the music” doesn't.
  private static let own = ["request", "task", "step", "action", "whole", "message", "email", "mail", "order", "purchase", "payment", "upload", "post", "job"]
  /// “Cancel this one” and “stop that download”. What they point at is what Swoop is doing.
  private static let pointed = Set((own + ["one", "thing", "process", "download", "chat", "conversation", "search", "draft", "reply", "text", "note", "run"]).flatMap { [$0, $0 + "s", $0.hasSuffix("y") ? $0.dropLast() + "ies" : $0 + "es"] })
  /// “Stop now” and “stop what you're doing”. With any other word, like “stop Spotify”, it is about something else.
  private static let small = ["now", "right", "here", "there", "please", "immediately", "instantly", "at", "for", "before", "with", "what", "whatever", "already", "a", "until", "or", "where", "as", "if", "when", "them", "and", "then", "but", "so", "because", "instead"]
  /// Where a new sentence begins although nobody heard a comma: “stop you’re deleting the wrong ones”.
  private static func unmarked(_ raw: [String], _ ended: Bool) -> Int? {
    let plain = raw.map { Dictation.plain($0).replacingOccurrences(of: "’", with: "'") }
    return (1..<max(1, min(raw.count, 6))).first { n in
      // The newest word may still be growing: “not” becomes “notifications”.
      guard ended || raw.count > n + 1, Rules.isStop(raw[..<n].joined(separator: " ")) else { return false }
      if n + 1 < plain.count, ["that is", "that was", "this is", "it is", "it was", "do not"].contains(plain[n] + " " + plain[n + 1]) { return true }
      return ["i", "i'm", "im", "i've", "ive", "i'll", "i'd", "you", "you're", "youre", "you've", "youve", "we", "we're", "we've", "we'll", "that's", "thats", "it's", "its", "he's", "she's", "they're", "don't", "dont", "not", "wait"].contains(plain[n])
    }
  }
  /// “Stop, that's wrong”: the stop is a sentence of its own.
  private static func breaks(_ raw: [String]) -> Bool {
    (1..<max(1, min(raw.count, 6))).contains { ".,!?;".contains(raw[$0 - 1].last ?? " ") && Rules.isStop(raw[..<$0].joined(separator: " ")) }
  }
  /// “Stop deleting them” is about the request, so it ends it as soon as that is clear.
  private static func endsThis(_ raw: [String], _ ended: Bool) -> Bool {
    var rest = raw.map(Dictation.plain).drop { ["please", "swoop", "ok", "okay", "hey", "no", "wait"].contains($0) }
    guard let verb = rest.popFirst(), ["stop", "cancel", "quit"].contains(verb) else { return false }
    let pointers = ["that", "this", "it", "those", "these"]
    var isPointing = false
    if let first = rest.first, pointers.contains(first) {
      // “Cancel those” can still become “cancel those reminders”.
      guard rest.count > 1 else { return ended }
      rest = rest.dropFirst()
      isPointing = first != "it"
      // “Cancel this email to Sam” is about it as well, and “cancel this email subscription” isn't.
      if isPointing, verb != "quit", let next = rest.first, pointed.contains(next) {
        guard let after = rest.dropFirst().first else { return ended }
        return (small + ["to", "from", "about", "of", "in", "on", "it", "it's", "that", "that's", "i", "you", "you're"]).contains(after) && (ended || rest.count > 2)
      }
    }
    // The newest word may still be growing.
    guard let next = rest.first else { return false }
    // “Quit Safari” closes an app.
    if verb == "quit", !next.hasSuffix("ing") { return false }
    // “Cancel my order from yesterday” is about another one.
    if ["the", "my", "your"].contains(next) { return rest.dropFirst().first.map { own.contains($0) && (next == "the" ? rest.count > 2 || ended : rest.count == 2 && ended) } ?? false }
    // “Cancel this meeting” and “stop that recording” are about a thing.
    guard small.contains(next) || !isPointing && next.count > 4 && next.hasSuffix("ing"), !others.contains(next) else { return false }
    return ended || rest.count > 1 || !(others + pointers).contains { $0.hasPrefix(next) }
  }
  /// “Stop deleting them” and “stop, that's the wrong page” leave nothing else to do. “Cancel that and open Notes”
  /// and “stop, I meant the other one” do.
  public static func onlyStops(_ text: String) -> Bool {
    let split = #"[,;:.!?–—]+(?:\s+|$)|\s+(?:and|then|but|so|because)\s+"#
    let lead = ["please", "swoop", "ok", "okay", "hey", "no", "wait", "whoa", "oh"]
    var text = text
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    if let start = unmarked(words, true) { text = words[..<start].joined(separator: " ") + ", " + words[start...].joined(separator: " ") }
    let parts = text.replacingOccurrences(of: split, with: "\n", options: [.regularExpression, .caseInsensitive]).split(separator: "\n").map(String.init)
      .drop { Rules.normal($0).split(separator: " ").allSatisfy { lead.contains(String($0)) } }
    func stops(_ part: String) -> Bool {
      let raw = part.split(whereSeparator: \.isWhitespace).map(String.init)
      return Rules.isStop(part) || breaks(raw) || endsThis(raw, true)
    }
    // Only a remark about it: “it has a mistake”, “I found it”, “not this one”.
    func remarks(_ part: String) -> Bool {
      let part = Rules.normal(part)
      return part.range(of: #"^(?:thats?|this|it|its|i|im|ive|we|they|he|she|there|wrong|not|no|yes|sorry|oops|never|don ?t|do not|youre|you (?:re|are|already|did|were|just|got|have|ve)|wait|hold on|hang on|(?:just )?(?:one|a) (?:sec|second|moment|minute))\b"#, options: .regularExpression) != nil
        && part.range(of: #"\b(?:(?:want|need|like|told|asked) you|should|instead|rather|please|(?:can|could|will|would) you|tell me|i (?:meant|mean|said|asked))\b"#, options: .regularExpression) == nil
    }
    guard let first = parts.first, stops(first) else { return false }
    return parts.dropFirst().allSatisfy { stops($0) || remarks($0) }
  }
  /// Words that only end or pause something Swoop does. They count at any time: meant for somebody else, they do little
  /// harm, and unheard they leave it saying yes to what they no longer want.
  private static func eases(_ text: String) -> Bool {
    switch Standing.parse(text) {
    case .end, .pause: return true
    default: return Later.cancels(text) != nil || Later.ending(text) != nil
    }
  }
  private mutating func command(
    _ raw: [String], _ transcript: String, _ seconds: Double, _ ended: Bool
  ) -> [Heard] {
    let works = isWorking || isBusy || isUrgent
    let phrase = raw.map(Dictation.plain).joined(separator: " ")
    guard !phrase.isEmpty else { return [] }
    if ended, Self.sleeps.contains(phrase) { return [.sleep] }
    // A “never mind” that was taken as a stop already isn't said twice.
    if ended, expected.contains(Rules.normal(transcript)), !braked || !Rules.isStop(transcript) {
      first = false
      return [.command(transcript, done: ahead.done)]
    }
    if ended, Self.murmurs.contains(phrase) { return [.ignored(transcript)] }
    if ended, let yes = Self.assent(phrase) {
      // “Send it”, said to somebody in the room an hour later, would send what they typed themselves.
      guard first || works || yes == .send && hasDraft || !ahead.done.isEmpty else { return [.ignored(transcript)] }
      first = false
      return [.yes(yes)]
    }
    if ended, Router.repeats(transcript) {
      first = false
      return [.command(transcript, done: [])]
    }
    if Rules.isStop(transcript) {
      let since = halts ?? seconds
      halts = since
      // “Stop” may go on as “stop watching the gate”, so it counts once nothing comes after it for a moment. With
      // nothing to stop it can wait for its end: “stop … recording”, “cancel this meeting”.
      let all = Rules.stopsAll(transcript)
      guard ended || isUrgent || seconds - since >= 0.3 && (works || all) else { return [] }
      guard all ? !halted : !braked else { return [] }
      (braked, halted, brakedWork) = (true, halted || all, works)
      return [all ? .halt : .stop]
    }
    halts = nil
    if !braked, Self.breaks(raw) || works && (Self.endsThis(raw, ended) || Self.unmarked(raw, ended) != nil) {
      (braked, brakedWork) = (true, works)
      return [.stop] + (ended ? command(raw, transcript, seconds, ended) : [])
    }
    if ended, braked, brakedWork || Self.breaks(raw), Self.onlyStops(transcript) { return [] }
    // The newest word is still growing, so decide on the ones before it.
    switch Dictation.match(ended ? raw : Array(raw.dropLast()), ended: ended) {
    case .found where isBusy:
      // Only the whole sentence says what the running request should do with it.
      guard ended else { return [] }
      guard first || Router.addressed(transcript) else { return [.ignored(transcript)] }
      first = false
      return [.command(transcript, done: ahead.done)]
    case .found(let start):
      let steps: [Intent]
      do {
        steps =
          start.before.isEmpty
          ? [] : try ahead.remaining(in: Router.route(Router.place(start.before), spoken: true))
        guard Router.leads(steps) else { throw RoutingError("I didn’t get the part before the text.") }
      } catch {
        // Speech before the text made no sense. Report it once it is complete.
        guard ended else { return [] }
        first = false
        return [.command(transcript, done: ahead.done)]
      }
      typing = true
      anything = false
      first = false
      scribe = Scribe()
      origin = scribe
      typed = ""
      words = WordStream()
      skip = start.start
      goes = Consent.sendsPrompt(raw.prefix(start.start).joined(separator: " "))
      let app = start.app.map { [Intent.app(Spoken.fix($0))] } ?? []
      return [.write(steps + app, field: start.field)] + type(raw, ended: ended)
    case .waiting where !ended, .none where !ended:
      // While something runs, nobody does a part of a sentence before the rest of it is there.
      guard eager != .none, !isBusy, !isUrgent else { return [] }
      let steps = ahead.observe(transcript, at: seconds, opens: eager == .opens)
      return steps.isEmpty ? [] : [.early(steps)]
    default:
      let meant = first || !ahead.done.isEmpty || Router.addressed(transcript) || Self.eases(transcript)
      guard meant else { return [.ignored(transcript)] }
      first = false
      return [.command(transcript, done: ahead.done)]
    }
  }

  private mutating func type(_ raw: [String], ended: Bool) -> [Heard] {
    // Words in the same breath as “write a prompt that says” are always text.
    let alone = skip == 0
    if skip > 0, !wrote, !anything {
      // The words that introduce the text can still grow: “that says” … “that says that”.
      switch Dictation.match(ended ? raw : Array(raw.dropLast()), ended: ended) {
      case .found(let again): skip = again.start
      case .waiting: return []
      case .none: break
      }
    }
    var body = Array(raw.dropFirst(skip))
    var plain = body.map(Dictation.plain)
    // The full sentence can turn out to be a command after a few words were typed.
    let back = typed.isEmpty ? [] : [Heard.fix(typed.count, "")]
    if !wrote || (ended && alone), !plain.isEmpty {
      // “write a prompt” … “that says …” with a pause in between.
      if !anything, ["that", "which", "saying"].contains(plain[0]),
        let count = Dictation.connector(ended ? plain : Array(plain.dropLast()))
      {
        if count < 0 {
          if !ended { return [] }
        } else {
          skip += count
          body = Array(raw.dropFirst(skip))
          plain = body.map(Dictation.plain)
          if plain.isEmpty { return [] }
        }
      }
      let phrase = plain.joined(separator: " ")
      if !alone {
      } else if ended {
        if Self.sleeps.contains(phrase) {
          typing = false
          return back + [.doneTyping, .sleep]
        }
        // “Stop” is a brake, so nothing goes. “Done” and “that's it” only end the prompt.
        if Self.finish.contains(phrase) { return back + finished(sends: !phrase.hasPrefix("stop")) }
        if goes, Dictation.keeps(phrase) {
          goes = false
          return back
        }
        if Self.scratches.contains(phrase) { return back + [.scratch] }
        if plain.count > 2, Self.scratched(at: 0, body, plain) {
          // “Scratch that. The door is red.” The rest is a sentence of its own.
          let rest = Array(body.dropFirst(2))
          scribe = origin
          words = WordStream()
          typed = ""
          skip = 0
          wrote = false
          return back + [.scratch] + type(rest, ended: true)
        }
        if Self.tidies.contains(phrase) { return back + [.tidy] }
        if Self.sends.contains(phrase) {
          typing = false
          return back + [.doneTyping, .yes(.send)]
        }
        // The comma tells “Swoop, that's not how I sign off” from “Swoop should be faster”.
        if plain.first == "swoop", body.count > 2 && body[0].hasSuffix(",") || Self.instructs(body.dropFirst().joined(separator: " ")) {
          typing = false
          return back + [.doneTyping, .command(body.dropFirst().joined(separator: " "), done: [])]
        }
        if let command = move(body) { return back + finished() + [.command(command, done: [])] }
      } else {
        // Commands are short, and their first sounds are easily misheard. Two words could
        // still turn into “scratch that”, so wait for the third.
        if plain.count < 3 { return [] }
        // The last word is still growing, so “stop t” may become “stop typing”.
        if Self.phrases.contains(where: { $0.hasPrefix(phrase) }) { return [] }
        // Whether this is said to Swoop or about it shows at the end, by the comma.
        if plain[0] == "swoop" { return [] }
        if Self.mayMove(plain) || move(body) != nil { return [] }
      }
    }
    // “… the report. Go to Claude.” types the report, then moves.
    var closing = false
    var brakes = false
    var then: String?
    var held = false
    if alone {
      if ended, let i = Self.turn(body, where: { move($0) != nil }) {
        then = move(Array(body[i...]))
        body.removeSubrange(i...)
        plain.removeSubrange(i...)
      } else if !ended,
        let i = Self.turn(body, where: { Self.mayMove($0.map(Dictation.plain)) || move($0) != nil })
      {
        body.removeSubrange(i...)
        plain.removeSubrange(i...)
        held = true
      }
    }
    // “… stop typing” at the end of a sentence.
    for phrase in Self.tail {
      if plain.count >= 2, Array(plain.suffix(2)) == phrase {
        body.removeLast(2)
        closing = ended
        brakes = phrase[0] == "stop"
        break
      }
      if !ended, plain.count >= 2, plain[plain.count - 2] == phrase[0],
        phrase[1].hasPrefix(plain[plain.count - 1])
      {
        body.removeLast(2)
        break
      }
      if !ended, plain.last == phrase[0] {
        body.removeLast()
        break
      }
    }
    // “… add a footer. Send it.” in one breath.
    var sending = false
    if ended, !closing, body.count > 2, Array(plain.suffix(2)) == ["send", "it"], plain.count == body.count,
      let before = body[body.count - 3].last, ".,!?;".contains(before)
    {
      body.removeLast(2)
      if before == "," || before == ";" { body[body.count - 1] = body[body.count - 1].dropLast() + "." }
      sending = true
    } else if ended, !closing, plain.count == body.count, let last = Dictation.signoff(body) {
      // “… make the button blue and send it.”
      body = Dictation.trimmed(body, by: last.words)
      sending = last.send
      if !last.send { goes = false }
    } else if ended, goes, Consent.holds("write a prompt that says " + body.joined(separator: " ")) {
      goes = false
    }
    if ended { body = Self.withoutScratched(body) }
    let settled = ended || held || body.count < plain.count
    let clean = Filler.strip(body, ended: ended)
    let text = scribe.write(words.update(clean, ended: settled), ended: ended)
    var events = [Heard]()
    if !text.isEmpty {
      wrote = true
      anything = true
      events.append(.text(text))
      typed += text
    }
    if ended, wrote {
      // Compare with the whole sentence, now that nothing can change.
      var again = origin
      let right = again.write(clean, ended: true)
      if right != typed {
        let same = zip(typed, right).prefix { $0 == $1 }.count
        scribe = again
        // The end of the sentence hasn't been typed yet, so leave it out and type the right one.
        let shown = typed.count - text.count
        if !text.isEmpty { events.removeLast() }
        let keep = min(same, shown)
        events.append(
          shown > keep ? .fix(shown - keep, String(right.dropFirst(keep))) : .text(String(right.dropFirst(keep))))
      }
    }
    if let then {
      events += finished() + [.command(then, done: [])]
    } else if closing {
      events += finished(sends: !brakes)
    } else if sending {
      typing = false
      events += [.doneTyping, .yes(.send)]
    } else if ended, wrote {
      events.append(.pause)
    }
    return events
  }
}
