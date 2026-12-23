import Foundation

/// What a stretch of speech means while the microphone stays on.
public enum Heard: Equatable, Sendable {
  /// Harmless first steps that can run while the user is still talking.
  case early([Intent])
  /// Run these steps, find the box, then type everything that follows.
  case write([Intent], field: String?)
  case text(String)
  /// The user paused. “Scratch that” removes text back to the previous pause.
  case pause
  case scratch, tidy
  case doneTyping
  /// A finished request. `done` lists the steps that already ran.
  case command(String, done: [Intent])
  case stop
  /// Turn the microphone off.
  case sleep
  /// Talk that wasn't meant for Swoop.
  case ignored(String)
  case manual(String)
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
  /// Words at the start of this utterance that are not part of the text.
  private var skip = 0
  private var wrote = false
  private var anything = false
  private var braked = false
  /// The first request after the button is pressed is always meant for Swoop.
  private var first = true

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

  /// “Swoop, scroll down” is a command. “Swoop should be faster” is a sentence.
  private static func instructs(_ text: String) -> Bool {
    guard let steps = try? Router.route(text, spoken: true) else { return false }
    return !steps.contains { if case .question = $0 { return true } else { return false } }
  }

  /// Every chunk repeats the whole utterance so far.
  public mutating func hear(_ transcript: String, at seconds: Double, ended: Bool) -> [Heard] {
    let raw = transcript.split(whereSeparator: \.isWhitespace).map(String.init)
    var events = [Heard]()
    if typing {
      events = type(raw, ended: ended)
    } else {
      events = command(raw, transcript, seconds, ended)
    }
    if ended { reset() }
    return events
  }
  private mutating func reset() {
    ahead = Ahead()
    words = WordStream()
    skip = 0
    wrote = false
    braked = false
  }
  /// Typing stopped for another reason, such as the user switching apps.
  public mutating func endTyping() { typing = false }

  private mutating func command(
    _ raw: [String], _ transcript: String, _ seconds: Double, _ ended: Bool
  ) -> [Heard] {
    let phrase = raw.map(Dictation.plain).joined(separator: " ")
    guard !phrase.isEmpty else { return [] }
    if ended, Self.sleeps.contains(phrase) { return [.sleep] }
    if ended, Router.repeats(transcript) {
      first = false
      return [.command(transcript, done: [])]
    }
    if Rules.isStop(transcript) {
      defer { braked = true }
      return braked ? [] : [.stop]
    }
    // The newest word is still growing, so decide on the ones before it.
    switch Dictation.match(ended ? raw : Array(raw.dropLast()), ended: ended) {
    case .found(let start):
      let steps: [Intent]
      do {
        steps =
          start.before.isEmpty
          ? [] : try ahead.remaining(in: Router.route(Router.place(start.before), spoken: true))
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
      words = WordStream()
      skip = start.start
      return [.write(steps, field: start.field)] + type(raw, ended: ended)
    case .waiting where !ended, .none where !ended:
      guard eager != .none else { return [] }
      let steps = ahead.observe(transcript, at: seconds, opens: eager == .opens)
      return steps.isEmpty ? [] : [.early(steps)]
    default:
      let meant = first || !ahead.done.isEmpty || Router.addressed(transcript)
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
    if !wrote, !plain.isEmpty {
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
          return [.doneTyping, .sleep]
        }
        if Self.finish.contains(phrase) {
          typing = false
          return [.doneTyping]
        }
        if Self.scratches.contains(phrase) { return [.scratch] }
        if Self.tidies.contains(phrase) { return [.tidy] }
        if Self.sends.contains(phrase) {
          return [.manual("Press Return yourself to send it.")]
        }
        if plain.first == "swoop", Self.instructs(body.dropFirst().joined(separator: " ")) {
          typing = false
          return [.doneTyping, .command(body.dropFirst().joined(separator: " "), done: [])]
        }
        for move in Self.moves where plain.starts(with: move) && plain.count > move.count {
          let command = Spoken.fix(body.joined(separator: " "))
          let name = command.split(separator: " ").dropFirst(move.count).joined(separator: " ")
          if known(name) {
            typing = false
            return [.doneTyping, .command(command, done: [])]
          }
        }
      } else {
        // The last word is still growing, so “stop t” may become “stop typing”.
        if Self.phrases.contains(where: { $0.hasPrefix(phrase) }) { return [] }
        if plain[0] == "swoop", plain.count < 4 { return [] }
        if plain.count <= 5,
          Self.moves.contains(where: { move in
            zip(move, plain).allSatisfy { $0 == $1 }
          })
        {
          return []
        }
      }
    }
    // “… stop typing” at the end of a sentence.
    var closing = false
    for phrase in Self.tail {
      if plain.count >= 2, Array(plain.suffix(2)) == phrase {
        body.removeLast(2)
        closing = ended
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
    let text = scribe.write(words.update(body, ended: ended || body.count < plain.count), ended: ended)
    var events = [Heard]()
    if !text.isEmpty {
      wrote = true
      anything = true
      events.append(.text(text))
    }
    if closing {
      typing = false
      events.append(.doneTyping)
    } else if ended, wrote {
      events.append(.pause)
    }
    return events
  }
}
