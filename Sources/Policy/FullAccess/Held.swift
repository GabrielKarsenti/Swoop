import Foundation

/// With full access only two things of the person hold a step: “don't send it yet” and “let me see it first”.
/// “Don't ask me”, “stop holding it back” and a time or a condition somewhere in a long request hold nothing.
extension Consent {
  /// `holds`, by the rule that goes with the access that is on.
  public static func keepsBack(_ said: String, sends: Bool = true) -> Bool {
    FullAccess.isOn ? plainlyHolds(said, sends: sends) : holds(said, sends: sends)
  }
  /// Whether something written for this request goes right away, with full access.
  static func goesRightAway(_ said: String) -> Bool {
    !plainlyHolds(said) && !isTied(said)
  }

  /// The newest words that say something about it decide.
  static func plainlyHolds(_ said: String, sends: Bool = true) -> Bool {
    for line in said.components(separatedBy: "\n").reversed() where !Rules.normal(line).isEmpty {
      if let holds = settles(line, sends) { return holds }
    }
    return false
  }
  /// What one line says: hold, go, or nothing about it.
  private static func settles(_ line: String, _ sends: Bool) -> Bool? {
    let raw = clean(line)
    let start = raw.range(of: letter, options: .regularExpression)
    let order = start.map { String(raw[..<$0.lowerBound]) } ?? raw
    let parts = clauses(order, wishes: true)
    var plain: Bool?, isDraft = false
    // “I want to read it first” needs its first words, and “I want to text Maya” is read without them.
    for (part, whole) in zip(parts, clauses(order)) {
      if asksToWait(whole, sends) {
        plain = true
      } else if has(part, lifts) || sends && has(part, #"^(?:send|post|submit) (?:it|that|this|them)\b"#) {
        plain = false
      } else if plain == nil, sends && verb(part) != nil || !sends && has(part, acting) {
        plain = false
      }
      if sends {
        if Self.isDraft(part, part) { isDraft = true }
        else if has(part, #"^(?:send|post|submit|text|email|message|tell|ask|prompt|reply|answer)\b"#) { isDraft = false }
      }
    }
    // Behind the words to write, only what they add at the very end is about sending them.
    let text = start.map { String(raw[$0.upperBound...]) } ?? ""
    let ending = clauses(text)
    if let last = ending.last {
      if ending.count > 1 ? asksToWait(last, sends, isOwn: false) : has(last, #"\w+ (?:\w+ )+?"# + dontSend + " " + object + #"(?: yet| first| for now)?$"#) && sends {
        return true
      }
      if sends, ending.count > 1, staysDraft(last) { isDraft = true }
      if sends, ending.dropFirst().contains(where: { has($0, #"^(?:send|post|submit) (?:it|that|this|them)$"#) }) { return false }
    }
    if plain == true || isDraft { return true }
    if plain == false { return false }
    // “Ok” and “continue” answer something that was held before. Alone in a request they say nothing.
    if parts.isEmpty || parts.contains(where: { has($0, goes) }) { return false }
    // “Wait” on its own. In a longer request it is one of the steps.
    let quiet = parts.filter { !has($0, "^(?:no|nope|oh|hey|swoop|please)$") }
    return !quiet.isEmpty && quiet.allSatisfy { has($0, #"^(?:no )?(?:wait|stop|don t|hold on|hang on|hold it|cancel(?: (?:it|that|this))?|never ?mind|not now)(?: (?:a|one) (?:second|sec|minute|moment|bit))?$"#) } ? true : nil
  }

  private static let dontSend =
    #"\b(?<!\bi )(?:don t|dont|do not|never|won t|not to|without) (?:(?:actually|even|just|ever|you) )?(?:send|sending|post|posting|submit|submitting)"#
  private static let object =
    #"(?:it|that|this|them|these|those|any|anything|(?:(?:the|my|your|any|that|this|those|these) )?(?:\w+ )?(?:emails?|messages?|texts?|prompts?|drafts?|replies|reply|posts?|comments?|notes?|answers?))(?: to (?!me\b)\w+(?: \w+)?)?"#
  private static let written =
    #"(?:it|that|this|them|(?:the|your|my) (?:\w+ )?(?:draft|text|message|email|reply|post|note|comment|prompt|answer|total|price|order|cart|amount|list|file|files|one)|what you (?:wrote|have|did))"#

  /// “Don't send it yet”, “let me see it first”, “not until I say so”. `isOwn` is false for words that may be meant for an AI,
  /// where only “it” is surely what Swoop is writing.
  private static func asksToWait(_ part: String, _ sends: Bool, isOwn: Bool = true) -> Bool {
    // “You never said not to send it”, “why don't you send it”, “I didn't say to wait for me”.
    if has(part, #"^(?:why|how come)\b|\b(?:didn t|did not|never|don t|do not) (?:(?:i|ever|even|have|want) ){0,2}(?:say|said|tell|told|ask|asked)\b"#) { return false }
    let look = #"(?:see|read|check|review|approve|edit|fix|look at|look over|go over|have a look at|take a look at)"#
    let soon = #"(?: (?:first|before(?:hand)?|before (?:you|it|that|i|anything|sending|posting|deleting|buying|paying) ?.*)(?: please)?)$"#
    let what = "(?: " + written + ")"
    // “Tell Maya not to send it yet” is for Maya.
    if has(part, #"^(?:text|tell|ask|message|email|dm) (?!(?:it|me|us)\b)\w+ (?:(?:to|that) )?(?:not to|don t|dont|do not|never|wait|hold|ask me|i ll|i will)\b"#) { return false }
    if sends, has(part, dontSend + #"\b.* (?:until|till|unless|before|without) (?:i|my|me|asking|checking|showing|telling)\b"#) { return true }
    // “Don't send it until the tests pass” is a condition, and “don't send me an email” is about something else.
    if sends, has(part, dontSend + #"\b(?! (?:me|us|a|an|another|to|more|twice|again)\b)(?!.* (?:twice|again|more than \w+|until|till|unless|before)\b)"#) { return true }
    if has(part, #"\b(?:let me|i (?:ll|will|want to|wanna|need to|have to|d like to|would like to|should|can)|(?:for|want) me to|(?:can|could|may) i) "# + look + what + (isOwn ? "?" : "") + soon) { return true }
    // “The first email” is no “first”, and neither is a list to look at before something else.
    if has(part, #"\b(?:show|send|read) (?:it |this |that |them )?(?:to )?me"# + what + (isOwn ? "?" : "") + soon) { return true }
    guard isOwn else { return false }
    if has(part, #"\bshow (?:it to )?me (?:\w+ ){0,5}before you (?:do|buy|pay|delete|order|install|book|send|post|submit|press|run)\b"#) { return true }
    if sends, has(part, #"^let me "# + look + what + "$") { return true }
    // “Let me send it”, “I'll send it myself”.
    if sends, has(part, #"^(?:let me|i ll|i will|i want to|i can) (?:send|post|submit) (?:it|that|this|them|the \w+) (?:myself|by myself|on my own)$|^(?:let me|i ll|i will) (?:send|post|submit) (?:it|that|this|them)$"#) { return true }
    if has(part, #"\b(?:don t|do not) (?:do|delete|buy|order|pay|install|press|run|remove|book|touch|change|move|start)\b.* (?:yet|(?:until|till|unless|before|without) (?:i|asking|checking|showing|telling)\b.*)$"#) { return true }
    // None of these with a “don't”, “without” or “you don't have to” in front.
    if has(part, #"\b(?:don t|do not|never|no|not|without|stop|quit|instead of|no more|needn t) "#) { return has(part, #"^(?:(?:no|but) )*not yet$|\bnot yet$"#) }
    return has(part, #"^hold (?:off\b|(?:it|this|that|them)(?: back)?(?: (?:there|for now|for me))?$)|\bhold off (?:on )?(?:sending|it|that|this|the)\b|\bnot yet$"#)
      || has(part, #"\b(?:ask|check with|run it by|confirm with) me (?:first|before)\b|\brun (?:it|this|that) by me\b"#)
      || has(part, #"\bwait (?:for me|for my (?:ok|okay|go|yes|approval|signal|answer|reply)|(?:until|till) i (?!m\b))"#)
      || has(part, #"\b(?:when|after|once|only if) i (?:say(?:$| (?:so|go|send|ok|okay|yes|it)\b)|approve|confirm|tell you|give you|(?:ve |have )?(?:read|seen|checked|reviewed|approved|looked)\b|(?:read|check|see|look at) (?:it|this|that|them))"#)
  }
  /// What ends a hold, also in the same breath.
  private static let lifts =
    #"\b(?:stop|quit|no more|don t|do not|never|without) (?:\w+ )?(?:hold|holding|wait|waiting|block|blocking) ?(?:it|this|that|them|things|anything|back|for me|for my \w+|on me)?(?: back)?$|^(?:i )?(?:say|said) yes\b|\bwork around it\b"#
  /// What answers something that was held before.
  private static let goes =
    #"^(?:yes|yeah|yep|ok|okay|sure|go(?: (?:ahead|on|for it))?|do (?:it|that)|looks? (?:good|great|fine|right)|perfect|great|good|fine|that s (?:fine|good|right)|(?:keep going|carry on|continue)\b.*|approved?(?: (?:it|that|all|everything))?)$|\b(?:don t|do not|never|stop|without) (?:\w+ )?(?:ask|asking) me\b|\b(?:do|complete|finish) everything\b|\b(?:on your own|auto approve|say yes to)\b"#
}
