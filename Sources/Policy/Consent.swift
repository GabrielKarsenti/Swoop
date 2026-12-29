import Foundation

/// What the user's own words already settle about sending. “… and send it” is a yes, and so is asking for a
/// prompt. “Draft …” means wait, and anything else means show it and ask. Only words the user said count, never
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

  /// Whether they plainly said to wait for them: “don't send it”, “let me see it first”, “not yet”. The latest
  /// words count. A condition or a later time is no such thing, see `waits`. “Don't send it” and “draft …” are
  /// about sending, so they hold nothing else back.
  public static func holds(_ said: String, sends: Bool = true) -> Bool {
    for line in said.components(separatedBy: "\n").reversed() where !Rules.normal(line).isEmpty {
      if keeps(line, sends) { return true }
      if sends ? judge(line).verdict == .send || goesAhead(line) : goesAhead(line) { return false }
    }
    return false
  }
  private static func keeps(_ line: String, _ sends: Bool) -> Bool {
    // “Ask Claude to show me the plan first” keeps nothing back here.
    if sends, isPrompt(line), judge(line).verdict == .send { return false }
    let raw = clean(line)
    let start = raw.range(of: letter, options: .regularExpression)
    let order = start.map { String(raw[..<$0.lowerBound]) } ?? raw
    let text = start.map { String(raw[$0.upperBound...]) } ?? ""
    let plain = Rules.normal(order), last = Rules.normal(text)
    var back = false
    for clause in clauses(order, wishes: true) {
      if takesBack(clause) { back = true } else if verb(clause) != nil || has(clause, acting) { back = false }
    }
    // “Check the total before you pay” is a job for Swoop. “Show me before you pay” isn't.
    let patterns = (sends ? unsent : []) + pauses.filter { !$0.contains("before you") }
    let tail = last.split(separator: " ").suffix(8).joined(separator: " ")
    return back || patterns.contains { has(plain, $0) }
      || patterns.contains { has(tail, $0 + #"(?: (?:it|that|this|yet|first|though|before|goes|out|you|send|to|them|him|her|so))*$"#) }
      || sends && (isDraft(order, plain) || clauses(text).last.map(staysDraft) == true) && !saysSend(order)
  }
  /// “… just a draft”, “… leave it in the box” after the words to write.
  static func staysDraft(_ clause: String) -> Bool {
    has(clause, #"^(?:(?:please|just|only|but|it s|this is|for now) )*(?:draft(?: (?:it|this|that))?|(?:as )?a draft|(?:keep|leave|save|make|have) (?:it|this|that) (?:(?:as|in|just|only|a|the|my) )*(?:drafts?|box))(?: (?:first|for now|please|only))*$"#)
  }
  /// “Draft a reply and send it” says both.
  private static func saysSend(_ order: String) -> Bool { clauses(order, wishes: true).contains { verb($0) != nil } }
  static let acting =
    #"^(?:do|delete|remove|trash|discard|clear|erase|empty|buy|order|book|reserve|pay|purchase|install|accept|restart|run|confirm)\b"#
  /// “Ok”, “go ahead”, “yes, delete it”: what held it before is over.
  private static func goesAhead(_ line: String) -> Bool {
    let parts = clauses(line, wishes: true)
    return parts.isEmpty || has(parts[0], acting) || has(parts[0], #"^(?:yes|yeah|ok|okay|go (?:ahead|on|for it)|looks? (?:good|great|fine|right)|perfect|great|good|sure|fine|yep|that s (?:fine|good|right))\b"#)
  }
  /// Whether a text to write is to stay a draft. Deleting one isn't.
  static func isDraft(_ order: String, _ plain: String) -> Bool {
    guard !has(plain, #"\b(?:send|post|submit) (?:\w+ ){0,3}draft\b"#) else { return false }
    let parts = clauses(order).filter { !has($0, #"^(?:delete|remove|trash|discard|clear|erase|empty|get rid of|throw (?:away|out)|open|show|find|read)\b"#) }
    return parts.contains { part in drafts.contains { has(part, $0) } || has(part, #"^draft(?:ing)?\b"#) }
  }

  /// Whether their own latest words put it off: “not yet”, “if it's under ten dollars”, “tomorrow”.
  /// That is what they asked for, so it holds even when nothing else has to be asked.
  public static func waits(_ said: String) -> Bool {
    if read(said).verdict == .hold { return true }
    guard let line = said.components(separatedBy: "\n").last(where: { !Rules.normal($0).isEmpty })?.lowercased() else { return false }
    let plain = Rules.normal(line.range(of: letter, options: .regularExpression).map { String(line[..<$0.lowerBound]) } ?? line)
    return pauses.contains(where: { has(plain, $0) }) || isTied(said)
  }
  /// Only a time or a condition: “if it's under ten dollars”, “tomorrow”.
  public static func isTied(_ said: String) -> Bool {
    guard var line = said.components(separatedBy: "\n").last(where: { !Rules.normal($0).isEmpty })?.lowercased() else { return false }
    let plain = Rules.normal(line.range(of: letter, options: .regularExpression).map { String(line[..<$0.lowerBound]) } ?? line)
    // “Tell Claude to run the tests tomorrow” still means tomorrow.
    if let start = line.range(of: words, options: .regularExpression) { line = String(line[..<start.lowerBound]) }
    let books = has(plain, #"\b(?:book|reserve)\b"#)
    // “Text Maya see you tomorrow” puts nothing off, and neither does the rest of what to tell her.
    var isMessage = false
    for clause in clauses(line, wishes: true) {
      if writes(clause) {
        isMessage = true
      } else if !isMessage || !has(clause, #"^(?:i|you|we|he|she|they|it|my|see|let)\b"#) {
        isMessage = false
        if depends(clause) || isLater(clause) && !books { return true }
      }
    }
    return false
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

  static func has(_ text: String, _ pattern: String) -> Bool {
    text.range(of: pattern, options: .regularExpression) != nil
  }

  /// Whether they ask for a prompt and don't keep it back. A prompt goes to the AI right away, also without “send it”.
  public static func sendsPrompt(_ said: String) -> Bool {
    if FullAccess.isOn { return goesRightAway(said) && said.components(separatedBy: "\n").contains(where: isPrompt) }
    for line in said.components(separatedBy: "\n").reversed() {
      let one = judge(line)
      if one.verdict != .ask { return one.verdict == .send && isPrompt(line) }
    }
    return false
  }
  /// Whether what the built-in rules just typed goes too: they said to send it, or it is a prompt.
  public static func sendsTyped(_ said: String) -> Bool {
    guard FullAccess.isOn else { return read(said).covers(nil) }
    return goesRightAway(said) && (read(said).covers(nil) || sendsPrompt(said) || clauses(clean(said), wishes: true).contains { verb($0) == "send" })
  }
  /// Whether the words are about something that is on the screen, so a prompt made of them needs a look at it.
  public static func pointsAtScreen(_ said: String) -> Bool {
    clean(said).range(of: #"\b(?:screen(?:shots?)?|pictures?|images?|photos?|charts?|graphs?|diagrams?|(?:right|on|in|over) here|looking at|(?:what|that|as|which) (?:i|you) (?:can )?see|(?:fix|explain|change|about|like|with|at) (?:this|that)(?!\s*:)|this (?:error|one|thing|button|window|message|bug|issue|part))\b"#, options: .regularExpression) != nil
  }
  private static let ai = #"(?:claude|cloud|clod|chat ?gpt|codex|codec|gemini)"#
  /// Without “um”, which stands in front of so much that is said out loud.
  static func clean(_ line: String) -> String {
    line.lowercased().replacingOccurrences(of: "’", with: "'")
      .replacingOccurrences(of: #"\b(?:u+m+|u+h+|uhm|erm?|hmm+)\b[,.]*\s*"#, with: "", options: .regularExpression)
  }
  /// “Write a prompt …”, “prompt it to …”, “tell Claude to …”. Not “open the prompt box” or “write a prompt in my notes”.
  private static func isPrompt(_ line: String) -> Bool {
    let raw = clean(line)
    let order = raw.range(of: letter, options: .regularExpression).map { String(raw[..<$0.lowerBound]) } ?? raw
    let kept = #"\b(?:in|into|to|on|inside) (?:(?:my|the|a|an|new|current|daily|this) )*(?:\w+ )?(?:notes?|obsidian|vault|docs?|documents?|files?|textedit|word|pages|journal|reminders?|clipboard|readme)\b"#
    // Where it goes stands before what it is about: “a prompt in my notes that says …”.
    let place = Rules.normal(raw).range(of: #"\bprompt (?:in|into|to|on|inside) (?:\w+ ){0,3}?\w+(?= (?:to|that|about|for|saying|asking|telling)\b|$)"#, options: .regularExpression)
      .map { String(Rules.normal(raw)[$0]) } ?? ""
    if has(Rules.normal(order), kept) || has(place, kept) { return false }
    let parts = clauses(order, wishes: true)
    if parts.contains(where: { has($0, #"^(?:save|copy|keep|put)\b|\bi can (?:paste|copy|use|reuse|save|keep)\b"#) }) { return false }
    let start = #"^(?:(?:so|alright|well|like|next|again|then|and) )*(?:(?:in|on|into|inside|open|switch to|go to|pull up) (?:\w+ ){1,5}?)?"#
    let between = #"(?:(?!(?:note|message|email|text|reply|comment|post|story|essay|script|code|function|page|doc|document|file|list|line|paragraph|about|on|in|of|for|to|the|that|this|with)\b)\w+ ){0,4}?"#
    let thing = #"prompt\b(?! (?:box|field|bar|button|file|folder|library|template|page|note|list|guide|injection|engineer\w*|optimi[sz]er)\b)"#
    // “It” is the chat, never a person. “Get it to …” needs the AI by name before it.
    let named = has(order, #"\b"# + ai + #"\b"#) ? [
      #"^(?:get|have) it (?:to )?\w"#, #"^ask (?:for|how|why|what|where|when|who|which|if|whether|about)\b"#,
      #"^(?:in|on|into) (?:(?:my|the|a|new) )*"# + ai + #"(?: \w+)? ask\b(?! me\b)"#,
    ] : []
    return parts.contains { part in
      !isLater(part) && (named + [
        start + #"(?:write|type|enter|send)(?: (?:me|us|up|out|down|um|uh))* (?:a|an|another|one more|the|this|that|my|new) "# + between + thing,
        start + #"(?:make|create|do|give|generate|compose)(?: (?:me|us|it|him|her|them|claude|up|um|uh))* (?:a|an|another|one more|new) "# + between + thing,
        start + #"prompt (?:it|him|her|them|"# + ai + #"|(?:the|that|this|my) (?:\w+ ){0,2}?(?:chat|session|agent|one))\b"#,
        start + #"(?:tell|ask) (?:(?:my |the )?"# + ai + #"\b(?! (?:app|window)\b)|it\b(?! to (?:me|him|her|them|us|everyone)\b))"#,
        start + #"(?:have|get) "# + ai + #"(?: code)? (?:to )?(?!(?:open|ready|running|up|started|going|here|back|installed|working|app|window|code|in|on|out|from|to)\b)\w"#,
        start + #"(?:reply|respond|answer)(?: back)? (?:to )?"# + ai + #"\b"#,
        start + #"(?:write|type)(?: \w+){0,4} (?:message|question|follow up|request)(?: \w+){0,2} (?:to|for) (?:(?:my|the|current|new|other) )*"# + ai + #"\b"#,
      ]).contains { has(part, $0) }
    }
  }
  /// Where the user's instructions end and the words to write begin.
  static let content =
    #"\b(?:(?:that|which) (?:says?|reads?|goes)|saying|(?<!\bi )say|says|reading|telling (?:him|her|them|it)|that i\b|that we\b)|[“"]|: "#
  /// The same in a message to someone, which can also begin with “asking”.
  static let letter = words + "|" + told
  /// Everything after “tell Claude” is for Claude: “ask Claude to show me the plan first” waits for nobody.
  private static let toldLead = #"(?<=\b(?:(?:tell|ask) (?:my |the )?(?:it|"# + ai + #")) )"#
  private static let told = toldLead + #"(?=\w)(?!(?:app|window|to (?:me|him|her|them|us|everyone))\b)"#
  private static let words =
    content + #"|(?<=\b(?:text|message|email|note|dm|imessage|reply|write)\b.{0,80} )asking (?!me\b)|"# + about
  /// What a prompt is about begins right after the word: “write a prompt to draft an email” is no draft.
  private static let about =
    #"(?<=\b(?:write|type|enter|make|create|do|give|generate|compose|draft)\b[^,.;!?]{0,60}\bprompt )(?:(?:in|into|on|for|to) (?:(?:my|the|a|an|new|current|other|same) )*\w+(?: code| chat| session)? )?(?:to|that|which|about|for|so|where|with|telling|having|getting)\b"#
  private static let doing = #"(?:send|sending|post|posting|submit|submitting)"#
  /// “Don't ask me” and “without asking me” say the opposite.
  private static let dontBother = #"(?<!\b(?:don t|do not|never|not to|without|stop|(?:don t|do not) (?:have|need) to|no need to) (?:\w{1,12} ){0,2})"#
  /// “Let me see it first”, “ask me”, “not yet”: wait, whatever it is about.
  static let pauses = [
    #"\blet me (?:see|read|check|review|look|approve|edit|fix|go over)\b"#,
    #"\bshow (?:me|it to me) (?:\w+ ){0,3}(?:first|before)\b"#,
    dontBother + #"\b(?:wait for|check with|run it by|ask) me\b"#, #"\bhold off\b"#, #"\bnot yet\b"#,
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
    has(clause, #"^(?:no|nope|stop|cancel|cancel (?:that|it|this)|don t|not now|no (?:don t|wait|stop|thanks|never|not).*|(?:please )?wait(?: (?:a|one|for a) (?:\w+ )?(?:second|sec|minute|moment|bit))?|(?:hold|hang) (?:on|up).*|never ?mind.*|(?:please )?(?:stop|quit|no more) (?!(?:hold|wait|ask|block|check|paus|stopp)ing\b)\w+ing\b.*|scratch that|forget (?:it|that|about (?:it|that))|on second thought.*|i changed my mind.*)$"#)
  }
  /// “Don't send it”.
  private static let unsent = [
    #"\b(?:don t|dont|do not|without|never|not to|before you|before|won t|shouldn t|not) (?:\w+ )?"# + doing + #"\b"#,
    #"\bdon t (?:hit|press|click) (?:enter|return)\b"#,
    #"\bi (?:ll|will|can) "# + doing + #"\b"#,
    // “I want to send a text to Maya” asks for it. “I want to send it myself” doesn't.
    doing + #" (?:it|that|this|them|the \w+) (?:myself|by myself|on my own)\b"#,
    #"\bi (?:ll|will|can|want to|wanna|need to) (?:see|read|check|review|approve|look)(?: (?:at|over))?(?: (?:it|that|this|them|the (?:draft|text|message|email|reply|post|note|comment)|first|before)\b|$)"#,
    #"\bfor me to (?:send|see|read|check|review|approve|look|edit)\b"#,
  ]
  private static let waits = unsent + pauses
  private static let drafts = [
    #"\bas a draft\b"#, #"\b(?:just|only) a draft\b"#, #"\ba (?:\w+ ){0,2}draft (?:of|for|to|reply|email|message|text)\b"#,
    #"\b(?:write|make|create|start|prepare|leave|save|keep|do|get)(?: \w+){0,5} drafts?\b"#,
    #"\bin (?:my )?drafts\b"#,
  ]
  /// A filler such as “like” only counts before “can you”, so “like the post” stays whole.
  private static let courtesy =
    #"^(?:(?:like|well|alright|basically|i mean|you know)(?= (?:(?:can|could|will|would) you|please)\b)|please|just|now|also|finally|lastly|swoop|hey|ok|okay|yes|yeah|actually|can you|could you|will you|would you|let s|i want you to|i need you to|i d like you to|you can|go ahead|to|(?:when|once|after) (?:you re|you are|it s|it is|that s) (?:done|finished|ready|written)|after that|for me)\s+"#

  /// “I want to text Maya” asks for it. That goes for messages only: “I'd like to buy one” may be a thought.
  private static let wish = #"^(?:i want to|i wanna|i need to|i have to|i d like to|i would like to)\s+"#

  private static func judge(_ line: String) -> Consent {
    let raw = clean(line)
    var order = raw
    var text = ""
    if let start = raw.range(of: letter, options: .regularExpression) {
      order = String(raw[..<start.lowerBound])
      text = String(raw[start.upperBound...])
    }
    let plain = Rules.normal(order)
    var verbs = [String]()
    var back = false
    for clause in clauses(order, wishes: true) {
      if takesBack(clause) {
        back = true
        verbs = []
      } else if let one = verb(clause) {
        back = false
        verbs.append(one)
      }
      // In “text Maya I'll be late if it rains” the condition is part of the message.
      let writes = writes(clause)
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
    // “Tell Claude to stop” and “ask Claude to show me the plan first” are for Claude, from the first word on.
    let isTold = ending.count == 1 && has(order, toldLead + "$")
      && !has(last, #"\bsend\b"#)
    if ending.count > 1, let final = ending.last,
      has(final, #"^(?:(?:please|just|now|go ahead|ok|okay) )*(?:send|post|submit|hit|press)(?: it| that| this| them| send| enter| return| the (?:message|prompt|email|text|reply|post|comment))?(?: now| right away| right now| for me| please| off| to (?:him|her|them|it|claude|chatgpt))*$"#),
      let one = verb(final)
    {
      verbs.append(one)
    }
    if let final = ending.last {
      if takesBack(final), !isTold { back = true }
      // “… and send it tomorrow”, “… send it if the tests pass”.
      if has(final, #"^(?:(?:please|just|only|now) )*(?:send|post|submit) (?:it|this|that|them|the prompt)\b"#), depends(final) || isLater(final) { back = true }
    }
    let tail = last.split(separator: " ").suffix(8).joined(separator: " ")
    let held =
      back || waits.contains { has(plain, $0) }
      || waits.contains { !(isTold && has(last, "^(?:to |that |if it (?:can|could|would) )?" + $0)) && has(tail, $0 + #"(?: (?:it|that|this|yet|first|though|before|goes|out|you|send|to|them|him|her|so))*$"#) }
    if held { return Consent(verdict: .hold, verbs: []) }
    let draft = isDraft(order, plain) || has(last, #"\bas a draft$"#) || ending.count > 1 && ending.last.map(staysDraft) == true
    // “Draft a reply and send it” says both, so ask.
    if draft { return Consent(verdict: verbs.isEmpty ? .hold : .ask, verbs: []) }
    // Somebody who asks for a prompt wants an answer to it, so it goes without “send it”.
    if verbs.isEmpty, isPrompt(line) { verbs = ["send"] }
    return Consent(verdict: verbs.isEmpty ? .ask : .send, verbs: verbs)
  }

  /// A part that holds the words of a message, so a time or an “if” in it belongs to them.
  private static func writes(_ clause: String) -> Bool {
    if has(clause, #"^(?:text|email|message|dm|imessage|tell|ask|reply|answer|write|say|let|type|dictate)\b"#) { return true }
    // “Send a text to Maya see you tomorrow” has the message in it. “Send a text to Maya tomorrow” only
    // says when, and so does “send the email I wrote tomorrow”.
    let start =
      #"^(?:send|shoot|drop|fire)(?:(?: (?!(?:it|that|this|them|the)\b)\w+){0,3}? (?:a|an|another)(?: \w+){0,2}?)? (?:text|message|email|note|dm|imessage|line|reply)\b(?: back)?(?: to\b)?"#
    guard let head = clause.range(of: start, options: .regularExpression) else { return false }
    let isNamed = clause[head].hasSuffix(" to")
    let rest = String(clause[head.upperBound...])
    let when = rest.range(
      of: #"\b(?:tomorrow|tonight|later|this evening|next (?:week|month|year|time)|in (?:a|an|\d+|two|three|five|ten|fifteen|twenty|thirty|half) |if|when|whenever|once|unless|until|till|after|as soon as|only if)\b"#,
      options: .regularExpression)
    let words = (when.map { String(rest[..<$0.lowerBound]) } ?? rest).split(separator: " ").map(String.init)
    let said: Set = [
      "i", "im", "you", "we", "it", "is", "are", "am", "hi", "hey", "hello", "yes", "no", "ok", "okay", "thanks", "thank", "love",
      "see", "happy", "good", "can", "could", "what", "where", "how", "do", "did", "let", "please", "sorry", "call", "come",
      "lol", "be", "there", "not", "don", "won",
    ]
    return words.count > (isNamed ? 3 : 0) || words.dropFirst(isNamed ? 1 : 0).contains(where: said.contains)
  }

  /// The parts of a request, without the polite words in front.
  static func clauses(_ text: String, wishes: Bool = false) -> [String] {
    text.replacingOccurrences(of: #"[,.;!?](?=\s|$)|\s[-–—]\s"#, with: " | ", options: .regularExpression)
      .components(separatedBy: "|").flatMap { part in
        (" " + Rules.normal(part) + " ")
          .replacingOccurrences(of: #" (?:and|then|but|so) "#, with: " | ", options: .regularExpression)
          .replacingOccurrences(of: #" (?:and|then|but|so) "#, with: " | ", options: .regularExpression)
          .components(separatedBy: "|")
      }.map { part in
        var clause = part.trimmingCharacters(in: .whitespaces)
        while let polite = clause.range(of: courtesy, options: .regularExpression)
          ?? (wishes ? clause.range(of: wish, options: .regularExpression) : nil)
        {
          clause.removeSubrange(polite)
        }
        return clause
      }.filter { !$0.isEmpty }
  }
  /// The kind of sending a part asks for. It has to begin with it, so “the one Maya will send”,
  /// “should I send it” and “if she agrees, …” don't count.
  static func verb(_ clause: String) -> String? {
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
