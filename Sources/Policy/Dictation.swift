import Foundation

/// “Open Claude and write a prompt that says …”: steps to run first, the box to use, and
/// where the user's own words begin.
public struct Dictation: Equatable, Sendable {
  public enum Match: Equatable, Sendable {
    case none
    /// This may become a request to type once the next word arrives.
    case waiting
    case found(Dictation)
  }
  public let before: String
  /// The box the user named, such as “prompt” or “search”.
  public let field: String?
  /// How many words come before the text to type.
  public let start: Int
  /// The app the box is in, when the user named one: “write a prompt in Claude”.
  public var app: String? = nil

  /// “Write a prompt that makes the button blue”: the user is writing, so what they say
  /// next most likely belongs in the same box.
  public static func writes(_ said: String) -> Bool {
    let words = Rules.normal(said).split(separator: " ").map(String.init)
    guard let verb = words.firstIndex(where: { ["write", "type", "dictate"].contains($0) }) else {
      return false
    }
    return words[verb...].prefix(6).contains {
      ["prompt", "message", "note", "email", "in", "that", "this", "down", "text"].contains($0)
    }
  }

  /// “… and send it” or “… but don't send it yet” at the end of the words to type is for Swoop, not
  /// part of the text. Gives how many words that is and whether to send. It has to be joined with
  /// “and” or “but”, or follow a comma or a full stop.
  public static func signoff(_ raw: [String]) -> (words: Int, send: Bool)? {
    let said = raw.map { plain($0).replacingOccurrences(of: "'", with: " ") }
    for count in stride(from: min(12, raw.count - 1), through: 2, by: -1) {
      let start = raw.count - count
      let joined = ["and", "but", "then"].contains(said[start])
      guard joined || raw[start - 1].last.map({ ".,!?;".contains($0) }) == true else { continue }
      let tail = said[start...].joined(separator: " ")
      if tail.range(of: sending, options: .regularExpression) != nil { return (count, true) }
      if tail.range(of: holding, options: .regularExpression) != nil { return (count, false) }
    }
    return nil
  }
  /// “Send this prompt” and the ways it gets misheard: “send us prompt”, “sent the prompt”.
  static let sendsPrompt =
    #"^(?:(?:ok|okay|alright|and|now|please|yes|yeah|so|to|just|go ahead and) )*(?:send|sent|submit|post) (?:off )?(?:(?:this|the|that|my|us|is|his|these) )?prompts?(?: (?:now|please|off|to claude|to chatgpt|to chat gpt|for me))*$"#
  private static let sending =
    #"^(?:(?:and|then|now|please|just|go ahead and) )*(?:(?:send|post|submit) (?:it|this|that|(?:this|the|us|my) (?:prompt|message))|(?:hit|press) (?:send|enter|return))(?: now| right away| right now| for me| please| off| to (?:claude|chatgpt|chat gpt))*$"#
  private static let holding =
    #"^(?:(?:and|but|then|please|just) )*(?:(?:don t|do not|never) (?:send|post|submit) (?:it|this|that)(?: yet| though| now)*|(?:send|post|submit) (?:it|this|that) (?:only )?(?:when|once|after|if) i (?:say so|say go|say it|say ok|say okay|say send it|tell you(?: to)?)|let me (?:see|read|check|review|look at|look over|approve) (?:it|this|that)(?: first| before(?: \w+){1,4})?|show (?:me|it to me) first|wait for me(?: to \w+)?)$"#
  /// “Don't send it yet” or “leave it as a draft”, said by itself after a pause.
  static func keeps(_ phrase: String) -> Bool {
    let said = Rules.normal(phrase)
    return said.range(of: holding, options: .regularExpression) != nil || Consent.staysDraft(said)
  }
  /// The text without that ending. A comma before it goes too.
  static func trimmed(_ raw: [String], by count: Int) -> [String] {
    var body = Array(raw.dropLast(count))
    if let last = body.last, let mark = last.last, ",;".contains(mark) { body[body.count - 1] = String(last.dropLast()) }
    return body
  }

  static func plain(_ word: String) -> String {
    word.lowercased().replacingOccurrences(of: "’", with: "'")
      .filter { $0.isLetter || $0.isNumber || $0 == "'" }
  }
  private static let polite: Set<String> = [
    "please", "just", "now", "swoop", "can", "could", "you", "go", "ahead", "and", "then", "start",
    "begin", "to", "also",
  ]
  private static let verbs: Set<String> = [
    "write", "type", "enter", "dictate", "put", "draft", "compose", "say", "insert", "jot",
    "writing", "typing", "dictating",
  ]
  /// These type whatever follows, even without naming a box.
  private static let literal: Set<String> = ["type", "dictate", "typing", "dictating", "insert"]
  static let boxes: Set<String> = [
    "prompt", "message", "chat", "composer", "text", "input", "search", "note", "document", "doc",
    "page", "comment", "reply", "subject", "body", "address", "box", "field", "bar", "email",
    "file", "caption", "title",
  ]
  private static let things: Set<String> = [
    "prompt", "message", "note", "text", "reply", "comment", "email", "sentence", "line",
    "paragraph", "caption", "post", "question", "response",
  ]
  private static let articles: Set<String> = [
    "the", "a", "an", "my", "this", "that", "new", "quick", "short", "me", "another", "these",
  ]
  private static let places: Set<String> = ["in", "into", "inside", "on", "to"]
  private static let here: Set<String> = ["here", "it", "there", "this", "that", "one"]
  private static let someone: Set<String> = [
    "it", "them", "him", "her", "claude", "chatgpt", "everyone", "me",
  ]

  private enum Lead { case none, partial, done(Int, String?, app: String? = nil) }

  /// Words that introduce the text: “that says”, “saying”, “asking it to”. Returns the count,
  /// nil when nothing fits, or -1 when more words are needed.
  static func connector(_ words: [String]) -> Int? {
    guard let first = words.first else { return -1 }
    var n = 0
    if ["that", "which", "to"].contains(first) {
      guard words.count > 1 else { return -1 }
      n = 1
    }
    switch words[n] {
    case "says", "say", "saying", "reads", "reading", "goes":
      n += 1
      // “that says that Swoop should…”: the second “that” is not part of the text.
      if n < words.count, words[n] == "that" { n += 1 }
      return n
    case "asks", "asking", "tells", "telling":
      n += 1
      guard n < words.count else { return -1 }
      if someone.contains(words[n]) { n += 1 }
      guard n < words.count else { return -1 }
      // “asking it to add a footer” gives the words to type. “asking for dinner ideas” and
      // “asking how it works” only describe them.
      return ["to", "that"].contains(words[n]) ? n + 1 : nil
    default: return nil
    }
  }

  private static func lead(_ words: [String], ended: Bool, first: Bool) -> Lead {
    var n = 0
    while n < words.count, polite.contains(words[n]), !verbs.contains(words[n]) { n += 1 }
    guard n < words.count else { return ended || n == 0 ? .none : .partial }
    let verb = words[n]
    guard verbs.contains(verb) else { return .none }
    n += 1
    if n < words.count, ["down", "out"].contains(words[n]), ["write", "type", "jot"].contains(verb) {
      n += 1
      return n < words.count || ended ? .done(n, nil) : .partial
    }
    let opened = n
    /// Nothing more was said, so a literal verb starts an empty dictation.
    func open() -> Lead {
      guard ended else { return .partial }
      return literal.contains(verb) ? .done(opened, nil) : .none
    }
    guard n < words.count else { return open() }
    if literal.contains(verb) {
      switch SavedPassword.start(Array(words[n...]), ended: ended) {
      case .yes: return .none
      case .maybe: return .partial
      case .no: break
      }
    }

    // “write into the prompt (box) …”
    if places.contains(words[n]) {
      n += 1
      while n < words.count, articles.contains(words[n]) { n += 1 }
      guard n < words.count else { return ended ? .none : .partial }
      guard boxes.contains(words[n]) else {
        return literal.contains(verb) && first ? .done(opened, nil) : .none
      }
      var name = words[n]
      n += 1
      while n < words.count, boxes.contains(words[n]) {
        if ["text", "chat"].contains(name) == false, ["box", "field", "bar"].contains(words[n]) {
          n += 1
        } else {
          name = words[n] == "box" || words[n] == "field" ? name : words[n]
          n += 1
        }
      }
      if n < words.count, let skip = connector(Array(words[n...])) {
        if skip < 0 { return ended ? .done(n, name) : .partial }
        n += skip
      } else if n == words.count, !ended {
        return .partial
      }
      return .done(n, name)
    }

    // “write a prompt that says …”
    var thing = n
    while thing < words.count, articles.contains(words[thing]) { thing += 1 }
    if thing == words.count { return ended ? open() : .partial }
    if things.contains(words[thing]) {
      let name = words[thing]
      var next = thing + 1
      var app: String?
      // “… in my current Claude that says”
      if next < words.count, places.contains(words[next]), words[next] != "to" {
        next += 1
        while next < words.count, articles.contains(words[next]) || words[next] == "current" {
          next += 1
        }
        guard next < words.count else { return ended ? .none : .partial }
        if !boxes.contains(words[next]), !here.contains(words[next]) { app = words[next] }
        if words[next] == "chat", next + 1 < words.count, words[next + 1] == "gpt" {
          app = "chatgpt"
          next += 1
        }
        next += 1
        if next < words.count, ["box", "field", "bar", "app", "window"].contains(words[next]) {
          next += 1
        }
      }
      guard next < words.count else {
        guard ended else { return .partial }
        return thing > n ? .done(next, name, app: app) : open()
      }
      if let skip = connector(Array(words[next...])) {
        if skip < 0 {
          guard ended else { return .partial }
        } else {
          return .done(next + skip, name, app: app)
        }
      }
      // “write a prompt about dogs” asks Swoop to come up with the words.
      if thing > n, !literal.contains(verb) { return .none }
    }
    if let skip = connector(Array(words[n...])), skip > 0, ["write", "type"].contains(verb) {
      return .done(n + skip, nil)
    }
    return literal.contains(verb) ? .done(opened, nil) : .none
  }

  /// Read a spoken request from its first words. Works on unfinished speech too.
  public static func match(_ raw: [String], ended: Bool) -> Match {
    let words = Spoken.verbs(raw.map(plain))
    guard !words.isEmpty else { return .none }
    var waiting = false
    for index in words.indices {
      let begins = index == 0
      let chained =
        index > 0
        && (["and", "then", "than"].contains(words[index - 1])
          || raw[index - 1].hasSuffix(",") || raw[index - 1].hasSuffix("."))
      // “in Claude write a prompt that says …”
      let inside =
        index > 1 && index <= 5 && ["in", "inside", "on"].contains(words[0])
        && verbs.contains(words[index])
      guard begins || chained || inside else { continue }
      if begins || chained, polite.contains(words[index]), !verbs.contains(words[index]), index > 0 {
        continue
      }
      switch lead(Array(words[index...]), ended: ended, first: begins || chained) {
      case .none: continue
      case .partial: waiting = true
      case .done(var count, var field, var app):
        // “write into the prompt, write a prompt that says …” repeats itself.
        while index + count < words.count {
          let rest = Array(words[(index + count)...])
          guard verbs.contains(rest[0]) || ["and", "then"].contains(rest[0]) else { break }
          let again = lead(rest, ended: ended, first: false)
          if case .done(let more, let name, let place) = again, let name {
            count += more
            field = field ?? name
            app = app ?? place
          } else if case .partial = again, !ended, rest.count <= 7 {
            return .waiting
          } else {
            break
          }
        }
        var before = Array(raw[..<index])
        while let last = before.last.map(plain), ["and", "then", "than", ""].contains(last) {
          before.removeLast()
        }
        var steps = before.joined(separator: " ")
        while let last = steps.last, ",.".contains(last) { steps.removeLast() }
        return .found(Dictation(before: steps, field: field, start: index + count, app: app))
      }
    }
    return waiting ? .waiting : .none
  }
}

/// Speech arrives as a growing transcript. Hand each word over once, after it has settled.
public struct WordStream: Equatable, Sendable {
  private var sent = [String]()
  public init() {}
  public mutating func update(_ words: [String], ended: Bool) -> [String] {
    // The newest word may still grow: “writ” becomes “writing”.
    let ready = ended ? words : Array(words.dropLast())
    guard !ready.isEmpty else { return [] }
    let old = sent.map(Dictation.plain)
    let new = ready.map(Dictation.plain)
    var start = 0
    while start < min(old.count, new.count), old[start] == new[start] { start += 1 }
    if start < old.count {
      // An earlier word was corrected. Continue after the last two words already sent.
      let tail = Array(old.suffix(2))
      let near = max(0, old.count - 4)
      let ends = (tail.count...max(tail.count, new.count)).filter { end in
        end <= new.count && end - tail.count >= max(0, near - 2)
          && Array(new[(end - tail.count)..<end]) == tail
      }
      start = ends.min { abs($0 - old.count) < abs($1 - old.count) } ?? old.count
    }
    guard start < ready.count else { return [] }
    let fresh = Array(ready[start...])
    sent = ready
    return fresh
  }
}

/// Takes hesitations out of dictated text: every “um” and “uh”, and “like” where it is clearly
/// filler. A “like” that could mean something stays.
public enum Filler {
  static let hesitations: Set<String> = ["um", "umm", "uh", "uhh", "uhm", "er", "erm"]
  private static let being: Set<String> = [
    "was", "were", "is", "am", "are", "i'm", "he's", "she's", "it's", "that's", "they're",
    "we're", "you're",
  ]
  private static let stress: Set<String> = [
    "really", "so", "super", "totally", "literally", "very", "basically",
  ]
  private static let joins: Set<String> = ["and", "but", "so"]
  private static let subjects: Set<String> = ["i", "we", "he", "she", "they", "the", "it's", "my"]
  /// “So, like I said” is a phrase of its own.
  static let telling: Set<String> = [
    "said", "say", "told", "mentioned", "wrote", "do", "did", "always", "asked", "promised",
  ]
  /// “I was like going home” is filler. “It was like going home” compares.
  private static let people: Set<String> = [
    "i", "you", "we", "he", "she", "they", "i'm", "he's", "she's", "they're", "we're", "you're",
  ]
  /// “You should like it” needs its verb.
  private static let liked: Set<String> = [
    "it", "this", "that", "these", "those", "the", "a", "an", "my", "your", "his", "her", "our", "their", "him",
    "them", "me", "us", "you", "what", "how",
  ]
  /// “I, um, like it” keeps its verb.
  private static let likers: Set<String> = [
    "i", "you", "we", "they", "would", "i'd", "look", "looks", "feel", "feels", "sound",
    "sounds", "just", "something", "really",
  ]

  /// “To like be able” and “it'll like go”: a helper word, “like” and then the real verb.
  private static let helpers: Set<String> = [
    "to", "will", "won't", "can", "can't", "could", "couldn't", "shouldn't", "it'll", "i'll", "we'll", "you'll", "they'll", "that'll", "it",
  ]
  private static let verbs: Set<String> = [
    "be", "kind", "sort", "go", "get", "do", "make", "have", "see", "try", "say", "use", "put", "take", "keep", "help", "actually",
    "really", "just", "show", "finish", "know", "move", "open", "start", "change", "add", "fix", "find", "give", "tell", "run",
    "turn", "come", "let", "expand", "switch",
  ]
  /// “How like it cut off”: nothing here can like anything.
  private static let links: Set<String> = ["how", "why", "where", "because", "if", "when", "once", "says"]
  private static let verbless: Set<String> = [
    "do", "does", "did", "don't", "doesn't", "didn't", "not", "is", "was", "be", "been", "it's", "that's", "are", "were", "much", "more",
    "exactly", "nothing", "anything", "also", "always", "never", "still", "act", "acts", "seem", "seems", "works", "work", "to", "it",
  ]
  /// “Like” that says nothing, told from the words around it.
  private static func idle(_ said: String, _ earlier: String, _ next: String, _ later: String, opens: Bool) -> Bool {
    guard !next.isEmpty else { return false }
    // “Like I said” and “like you told me”.
    if ["i", "you", "we", "he", "she", "they"].contains(next), telling.contains(later) { return false }
    if next == "like" { return true }
    if ["if", "once", "because", "maybe", "basically"].contains(next) || (next == "when" && opens) {
      return opens || !(verbless.contains(said) || likers.contains(said))
    }
    if helpers.contains(said), said != "it", verbs.contains(next) { return true }
    if links.contains(said), next.first?.isNumber != true { return true }
    if said == "do", earlier == "to", ["some", "a", "an"].contains(next) { return true }
    // “…, like it still has the box open.”
    return opens && ["it", "it's", "we", "you", "they", "he", "she"].contains(next)
      && ["still", "just", "doesn't", "don't", "can't", "keeps", "shows", "only", "also"].contains(later)
  }

  public static func strip(_ words: [String], ended: Bool) -> [String] {
    let plain = words.map(Dictation.plain)
    var kept = [String]()
    var said = ""
    var earlier = ""
    for (i, word) in words.enumerated() {
      let next = i + 1 < words.count ? plain[i + 1] : ""
      let later = i + 2 < words.count ? plain[i + 2] : ""
      var drop = hesitations.contains(plain[i])
      var commas = false
      if plain[i] == "like" {
        let before = kept.last ?? ""
        commas = word.hasSuffix(",") && (kept.isEmpty || ",.?!".contains(before.last ?? " "))
        let hesitated =
          hesitations.contains(next) || (i > 0 && hesitations.contains(plain[i - 1]))
        drop =
          commas || (hesitated && !likers.contains(said))
          // “Like 3 hours” means about 3 hours, so it stays before a number.
          || (being.contains(said)
            && (stress.contains(next)
              || (next.hasSuffix("ing") && (people.contains(said) || people.contains(earlier)))))
          || ["should", "gonna"].contains(said) && !next.isEmpty && !liked.contains(next)
          || joins.contains(said) && subjects.contains(next) && !later.isEmpty && !telling.contains(later)
          || idle(said, earlier, next, later, opens: before.isEmpty || ",.?!".contains(before.last ?? " "))
        // The next words decide, so wait for them.
        if !drop, !ended, next.isEmpty || (joins.contains(said) && subjects.contains(next) && later.isEmpty) { break }
      }
      guard drop else {
        kept.append(word)
        (earlier, said) = (said, plain[i])
        continue
      }
      guard let last = kept.indices.last else { continue }
      if commas, kept[last].hasSuffix(",") { kept[last].removeLast() }
      if let end = word.last, ".?!".contains(end) {
        while kept[last].hasSuffix(",") { kept[last].removeLast() }
        if !".?!".contains(kept[last].last ?? " ") { kept[last].append(end) }
      }
    }
    return kept
  }
}

/// Turns settled words into text: capitals, spoken punctuation and names.
public struct Scribe: Equatable, Sendable {
  private var capital = true
  private var spaced = false
  private var held: String?
  private var last = ""
  public init() {}
  private static let marks = [
    "comma": ",", "period": ".", "colon": ":", "semicolon": ";", "ellipsis": "…",
  ]
  private static let pairs = [
    "question mark": "?", "exclamation mark": "!", "exclamation point": "!", "full stop": ".",
    "open quote": "“", "close quote": "”", "open quotes": "“", "close quotes": "”",
    "open parenthesis": "(", "close parenthesis": ")",
  ]
  private static let starters = Set(pairs.keys.map { $0.components(separatedBy: " ")[0] })
  // “a period of time” names the word. “the end period” ends a sentence.
  private static let naming: Set<String> = [
    "a", "an", "the", "this", "that", "each", "every", "time", "trial", "grace", "first", "last",
    "same", "one", "of", "free", "long", "short", "class",
  ]
  private static let names = [
    "clod": "Claude", "claud": "Claude", "clawd": "Claude", "jamail": "Gmail",
    "i": "I", "i'm": "I’m", "i'll": "I’ll", "i've": "I’ve", "i'd": "I’d", "claude": "Claude",
    "chatgpt": "ChatGPT", "swoop": "Swoop", "skydive": "Skydive", "google": "Google",
    "chrome": "Chrome", "gmail": "Gmail", "github": "GitHub", "obsidian": "Obsidian",
    "codex": "Codex", "openai": "OpenAI", "youtube": "YouTube", "mac": "Mac", "iphone": "iPhone",
    "monday": "Monday", "tuesday": "Tuesday", "wednesday": "Wednesday", "thursday": "Thursday",
    "friday": "Friday", "saturday": "Saturday", "sunday": "Sunday", "english": "English",
  ]
  private mutating func mark(_ sign: String) -> String {
    let opens = sign == "“" || sign == "("
    let text = opens && spaced ? " " + sign : sign
    spaced = !opens
    if [".", "?", "!"].contains(sign) { capital = true }
    last = ""
    return text
  }
  private mutating func word(_ raw: String) -> String {
    let key = raw.lowercased().replacingOccurrences(of: "’", with: "'")
    var text = Self.names[key] ?? raw
    if capital, let first = text.first, text != "iPhone" {
      text = first.uppercased() + text.dropFirst()
    }
    if let end = raw.last { capital = ".?!".contains(end) }
    last = Dictation.plain(raw)
    defer { spaced = true }
    return (spaced ? " " : "") + text
  }
  public mutating func write(_ words: [String], ended: Bool = false) -> String {
    var text = ""
    for raw in words {
      let key = Dictation.plain(raw)
      if let first = held {
        held = nil
        if let sign = Self.pairs[Dictation.plain(first) + " " + key] {
          text += mark(sign)
          continue
        }
        text += word(first)
      }
      if let sign = Self.marks[key], spaced, !Self.naming.contains(last) {
        text += mark(sign)
      } else if Self.starters.contains(key), !Self.naming.contains(last) {
        held = raw
      } else {
        text += word(raw)
      }
    }
    if ended, let first = held {
      held = nil
      text += word(first)
    }
    return text
  }
}
