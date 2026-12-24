import Foundation

/// What the user's own words already settle about sending. “… and send it” is a yes, “draft …”
/// means wait, and anything else means show it and ask. Only words the user said count, never
/// the text of a message or a page.
public struct Consent: Equatable, Sendable {
  public enum Verdict: Equatable, Sendable { case send, hold, ask }
  public let verdict: Verdict
  /// What they said to do, one for each time: send, post or submit. Each covers one message.
  public let verbs: [String]

  /// Later words win: “draft a reply”, then “ok, send it”.
  public static func read(_ said: String) -> Consent {
    for line in said.components(separatedBy: "\n").reversed() {
      let one = judge(line)
      if one.verdict != .ask { return one }
    }
    return Consent(verdict: .ask, verbs: [])
  }

  /// Whether their own latest words put it off: “not yet”, “if it's under ten dollars”, “tomorrow”.
  /// That is what they asked for, so it holds even when nothing else has to be asked.
  public static func waits(_ said: String) -> Bool {
    if read(said).verdict == .hold { return true }
    guard var line = said.components(separatedBy: "\n").last(where: { !Rules.normal($0).isEmpty })?.lowercased() else { return false }
    if let start = line.range(of: content, options: .regularExpression) { line = String(line[..<start.lowerBound]) }
    let plain = Rules.normal(line)
    return pauses.contains { has(plain, $0) } || depends(plain)
      || isLater(plain) && !has(plain, #"\b(?:book|reserve)\b"#)
  }

  /// Whether this covers a button with this name, or Return when there is none.
  public func covers(_ label: String?) -> Bool {
    guard verdict == .send else { return false }
    guard let label else { return true }
    let words = Set(Rules.normal(label).split(separator: " ").map(String.init))
    if !words.isDisjoint(with: ["post", "publish", "tweet", "comment"]) { return verbs.contains("post") }
    if words.contains("submit") { return verbs.contains("submit") }
    return words.contains("send") && verbs.contains("send")
  }

  // MARK: Reading the words

  private static func has(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: .regularExpression) != nil
  }
  /// Where the user's instructions end and the words to write begin.
  static let content =
    #"\b(?:(?:that|which) (?:says?|reads?|goes)|saying|(?<!\bi )say|says|reading|telling (?:him|her|them|it)|that i\b|that we\b)|[“"]|: "#
  private static let doing = #"(?:send|sending|post|posting|submit|submitting)"#
  /// “Let me see it first”, “ask me”, “not yet”: wait, whatever it is about.
  static let pauses = [
    #"\blet me (?:see|read|check|review|look|approve|edit|fix|go over)\b"#,
    #"\bshow (?:me|it to me) (?:\w+ ){0,3}(?:first|before)\b"#,
    #"\b(?:wait for|check with|run it by|ask) me\b"#, #"\bhold off\b"#, #"\bnot yet\b"#,
    #"\b(?:until|till|unless|when|after|once) i (?:say (?:so|send|ok|okay|yes|go|it)|approve|tell you|confirm|ve|have|read|check|look)\b"#,
    #"\bbefore you (?:do|buy|pay|delete|order|install|book)\b"#,
  ]
  private static let oneself =
    #"(?:done|finished|finishes|ready|written|open|opened|opens|loaded|loads|load|there|up|filled|complete|appears|shows up|pops up|comes up)"#
  /// “If it's under ten dollars”, “when the price drops”, “unless it's from Maya”. Swoop can't be
  /// trusted to judge that, so it isn't a yes. What Swoop waits for by itself, such as “when it's
  /// loaded” or “once you're done”, is no condition.
  static func depends(_ plain: String) -> Bool {
    let text = plain.replacingOccurrences(
      of: #"\b(?:ask|tell|text|message|email|let)(?: \w+){1,3} (?:if|whether|when)\b"#, with: " ", options: .regularExpression)
    return [
      #"\b(?:if|only if)\b(?! (?:there s|there is|there are|i have|i ve got|possible|you can|you could|needed|necessary|you need to|you have to|it asks)\b)"#,
      #"\b(?:unless|whenever|as soon as|in case|provided|assuming|as long as|depending on)\b"#,
      #"\b(?:when|once|until|till|after)\b (?!(?:it|that|the \w+|they|everything)(?: (?:s|is|has|are|re))? "# + oneself
        + #"\b)(?:i|he|she|they|we|it|its|the \w+ \w+|my \w+ \w+|prices?|\w+ (?:is|are|says|replies|answers|agrees|gets|comes|goes|drops))\b"#,
    ].contains { has(text, $0) }
  }
  /// “Tomorrow” or “in ten minutes”. Nothing is scheduled, so it must not happen now.
  static func isLater(_ plain: String) -> Bool {
    [
      #"(?<!\bfor )(?<!\bfrom )(?<!\bby )\b(?:tomorrow|tonight|this evening|next (?:week|month|year|time))\b(?! s\b)"#,
      #"\blater\b(?! (?:than|one|version|date)\b)"#, #"\b(?:someday|some day|eventually|one day)\b"#,
      #"\bin (?:a|an|\d+|two|three|five|ten|fifteen|twenty|thirty|a few|a couple(?: of)?|half an) (?:\w+ )?(?:seconds?|minutes?|hours?|days?|weeks?|months?)\b"#,
      #"\b(?:it|that|this|them) (?:at (?:\d|noon|midnight|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)|on (?:mon|tues|wednes|thurs|fri|satur|sun)day|in the (?:morning|afternoon|evening))"#,
    ].contains { has(plain, $0) }
  }
  /// “Wait”, “actually no”, “never mind”: what they asked for before that no longer counts.
  static func takesBack(_ clause: String) -> Bool {
    has(clause, #"^(?:no|nope|stop|cancel|cancel (?:that|it|this)|don t|not now|no (?:don t|wait|stop|thanks|never|not).*|(?:please )?wait(?: (?:a|one|for a) (?:\w+ )?(?:second|sec|minute|moment|bit))?|(?:hold|hang) (?:on|up).*|never ?mind.*|scratch that|forget (?:it|that|about (?:it|that))|on second thought.*|i changed my mind.*)$"#)
  }
  /// “Don't send it”.
  private static let waits = [
    #"\b(?:don t|dont|do not|without|never|not to|before you|before|won t|shouldn t|not) (?:\w+ )?"# + doing + #"\b"#,
    #"\bdon t (?:hit|press|click) (?:enter|return)\b"#,
    #"\bi (?:ll|will|can|want to|wanna|need to) (?:send|post|submit|see|read|check|review|approve|look)\b"#,
    #"\bfor me to (?:send|see|read|check|review|approve|look|edit)\b"#,
  ] + pauses
  private static let drafts = [
    #"\bas a draft\b"#, #"\b(?:just|only) a draft\b"#, #"\ba (?:\w+ ){0,2}draft (?:of|for|to|reply|email|message|text)\b"#,
    #"\b(?:write|make|create|start|prepare|leave|save|keep|do|get)(?: \w+){0,5} drafts?\b"#,
    #"\bin (?:my )?drafts\b"#,
  ]
  private static let courtesy =
    #"^(?:please|just|now|also|finally|lastly|swoop|hey|ok|okay|yes|yeah|actually|can you|could you|will you|would you|let s|i want you to|i need you to|i d like you to|you can|go ahead|to|(?:when|once|after) (?:you re|you are|it s|it is|that s) (?:done|finished|ready|written)|after that|for me)\s+"#

  private static func judge(_ line: String) -> Consent {
    let raw = line.lowercased().replacingOccurrences(of: "’", with: "'")
    var order = raw
    var text = ""
    if let start = raw.range(of: content, options: .regularExpression) {
      order = String(raw[..<start.lowerBound])
      text = String(raw[start.upperBound...])
    }
    let plain = Rules.normal(order)
    var verbs = [String]()
    var back = false
    for clause in clauses(order) {
      if takesBack(clause) {
        back = true
        verbs = []
      } else if let one = verb(clause) {
        back = false
        verbs.append(one)
      }
      // In “text Maya I'll be late if it rains” the condition is part of the message.
      let writes = has(clause, #"^(?:text|email|message|dm|imessage|tell|ask|reply|answer|write|say|let|type|dictate)\b"#)
      let sends = has(clause, #"^(?:send|post|submit|publish|forward|hit|press)\b"#)
      if !writes && (depends(clause) || sends && isLater(clause))
        || has(clause, #"^(?:text|email|message|dm|imessage) \w+ (?:tomorrow|tonight|later|next week)$"#)
      {
        back = true
        break
      }
    }
    // After the words to write, only a plain “and send it” at the very end is an instruction.
    let last = Rules.normal(text)
    let ending = clauses(text)
    if ending.count > 1, let final = ending.last,
      has(final, #"^(?:(?:please|just|now|go ahead|ok|okay) )*(?:send|post|submit|hit|press)(?: it| that| this| them| send| enter| return| the (?:message|prompt|email|text|reply|post|comment))?(?: now| right away| right now| for me| please| off| to (?:him|her|them|it|claude|chatgpt))*$"#),
      let one = verb(final)
    {
      verbs.append(one)
    }
    if let final = ending.last, takesBack(final) { back = true }
    let tail = last.split(separator: " ").suffix(8).joined(separator: " ")
    let held =
      back || waits.contains { has(plain, $0) }
      || waits.contains { has(tail, $0 + #"(?: (?:it|that|this|yet|first|though|before|goes|out|you|send|to|them|him|her|so))*$"#) }
    if held { return Consent(verdict: .hold, verbs: []) }
    let sendsDraft = has(plain, #"\b(?:send|post|submit) (?:\w+ ){0,3}draft\b"#)
    let draft =
      !sendsDraft
      && (drafts.contains { has(plain, $0) } || clauses(order).contains { has($0, #"^draft(?:ing)?\b"#) }
        || has(last, #"\bas a draft$"#))
    // “Draft a reply and send it” says both, so ask.
    if draft { return Consent(verdict: verbs.isEmpty ? .hold : .ask, verbs: []) }
    return Consent(verdict: verbs.isEmpty ? .ask : .send, verbs: verbs)
  }

  /// The parts of a request, without the polite words in front.
  static func clauses(_ text: String) -> [String] {
    text.replacingOccurrences(of: #"[,.;!?](?=\s|$)|\s[-–—]\s"#, with: " | ", options: .regularExpression)
      .components(separatedBy: "|").flatMap { part in
        (" " + Rules.normal(part) + " ")
          .replacingOccurrences(of: #" (?:and|then|but|so) "#, with: " | ", options: .regularExpression)
          .replacingOccurrences(of: #" (?:and|then|but|so) "#, with: " | ", options: .regularExpression)
          .components(separatedBy: "|")
      }.map { part in
        var clause = part.trimmingCharacters(in: .whitespaces)
        while let polite = clause.range(of: courtesy, options: .regularExpression) {
          clause.removeSubrange(polite)
        }
        return clause
      }.filter { !$0.isEmpty }
  }
  /// The kind of sending a part asks for. It has to begin with it, so “the one Maya will send”,
  /// “should I send it” and “if she agrees, …” don't count.
  private static func verb(_ clause: String) -> String? {
    let words = clause.split(separator: " ").map(String.init)
    guard let first = words.first else { return nil }
    let next = words.count > 1 ? words[1] : ""
    switch first {
    case "send": return ["button", "icon", "later", "box"].contains(next) ? nil : "send"
    case "post", "publish", "tweet": return ["office", "button", "malone"].contains(next) ? nil : "post"
    case "submit": return next == "button" ? nil : "submit"
    case "text", "email", "message", "dm", "imessage":
      // “Text mom I'm late” sends. “Text box” and “email from Maya” are things.
      return next.isEmpty
        || [
          "box", "field", "file", "size", "message", "messages", "in", "on", "from", "about", "is", "app",
          "icon", "button", "and", "i", "with", "of", "thread", "list", "to", "at", "here",
        ].contains(next) ? nil : "send"
    case "forward":
      return ["button", "icon", "slash"].contains(next) || next.isEmpty ? nil : "send"
    case "shoot", "drop", "fire":
      return words.contains { ["message", "text", "email", "note", "line", "dm"].contains($0) } ? "send" : nil
    case "hit", "press", "click", "tap":
      let key = next == "the" && words.count > 2 ? words[2] : next
      switch key {
      case "send", "enter", "return": return "send"
      case "post", "publish", "tweet": return "post"
      case "submit": return "submit"
      default: return nil
      }
    default: return nil
    }
  }
}
