import Foundation

/// Hears when somebody wants to end the call: “hang up”, “bye-bye”, “okay thanks, talk to you
/// later”, “open Safari and then hang up”. “Tell Sam goodbye” and “don't hang up” don't end it.
public enum Goodbye {
  /// What the words could be besides a goodbye.
  public enum Moment: Sendable {
    /// Nothing is waiting for words.
    case open
    /// Swoop asked something, so “see you tomorrow” may be the answer.
    case answering
    /// Words go into a box, so “bye” may be the end of an email.
    case typing
  }

  /// Nil when the call goes on. Otherwise what was asked for before the goodbye, often nothing.
  public static func rest(of text: String, _ moment: Moment = .open) -> String? {
    let ends = moment == .open ? any : moment == .answering ? sure : clear
    func isGoodbye(_ text: String) -> Bool { matches(Rules.normal(text), ends) }
    if isGoodbye(text) { return "" }
    // What is typed already is in the box, and what comes with “hang up” would be typed too.
    guard moment != .typing else { return nil }

    var sentences = split(text)
    var said = false
    while let last = sentences.last, isGoodbye(last) || matches(Rules.normal(last), small) {
      said = said || isGoodbye(last)
      sentences.removeLast()
    }
    if said { return sentences.joined(separator: " ") }

    // “Open Safari and then hang up.”
    guard let last = split(text).last, let place = last.range(of: joined, options: .regularExpression) else { return nil }
    let first = Rules.normal(String(last[..<place.lowerBound]))
    guard !first.isEmpty, !matches(first, tells) else { return nil }
    return (split(text).dropLast() + [String(last[..<place.lowerBound])]).joined(separator: " ")
  }

  private static func matches(_ text: String, _ shape: NSRegularExpression) -> Bool {
    shape.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }
  private static func split(_ text: String) -> [String] {
    var sentences = [String]()
    var current = ""
    for word in text.split(whereSeparator: \.isWhitespace) {
      current += (current.isEmpty ? "" : " ") + word
      guard let last = word.last, ".!?…".contains(last) else { continue }
      sentences.append(current)
      current = ""
    }
    return current.isEmpty ? sentences : sentences + [current]
  }

  /// These can only be about the call.
  private static let hangs =
    "hang up(?: on me)?(?: (?:the|this|my|our) (?:phone|call|phone call))?|hang (?:it|this|the (?:phone|call)) up|hanging up"
    + "|(?:end|ending|stop|finish|close|leave|drop|exit|quit|cut|terminate|disconnect)(?: (?:the|this|our|my))?(?: (?:phone|voice))? call"
    + "|disconnect(?: me)?|(?:i m |we re )?done with (?:the|this|our) call"
  /// Speech comes out as “by by” or “buy buy” too.
  private static let byes = "(?:good ?)?bye(?: ?(?:good ?)?bye)*|goodbyes?|(?:by|buy|bi) (?:by|buy|bi|bye)|bye (?:by|buy)|bu[hb]? ?bye"
  private static let farewells =
    "(?:i ll |i will )?(?:see|catch|talk to|speak to) (?:you|ya|u)(?: (?:later|soon|around|tomorrow|tonight|then|next time|in a bit|later on))?|talk (?:later|soon)"
    + "|good ?night|take care|farewell|have a (?:good|great|nice) (?:one|day|night|evening|weekend)"
    + "|(?:i ve |i )?(?:gotta|got to|have to|need to|should) (?:go|run)|that s (?:all|it|everything) for (?:now|today|tonight)|that s (?:all|everything) i need(?:ed)?"
    + "|(?:i m|we re) done (?:here|for (?:now|today|tonight))|over and out|peace out"
  private static let polite =
    "ok|okay|k|all ?right|alright|well|so|um|uh|oh|hey|yeah|yes|yep|yup|no|nope|and|then|now|just|please|great|good|cool|nice|perfect|awesome|amazing|wonderful|excellent|fine|sweet"
    + "|swoop|claude|man|buddy|dude|bro|anyway|anyways|right now|already|immediately|for (?:me|now|today)|got it|sounds good|never ?mind"
    + "|(?:thanks|thank you|thx)(?: (?:so much|very much|a lot|again|for (?:that|this|everything|(?:your|the|all your|all the) help)))?|(?:i )?appreciate (?:it|that|you)"
    + "|that s (?:great|good|perfect|fine|awesome|cool|nice|ok|okay|all|it|everything|enough)|i m (?:good|done|all set|finished)|we re (?:good|done|all set)"
  private static let asks =
    "(?:you )?can (?:you|we|i)|could (?:you|we)|would you|will you|you can|we can|you may|go ahead and|let s|i want (?:you )?to|i d like (?:you )?to|i would like (?:you )?to|i need (?:you )?to"
    + "|i m (?:going to|gonna)|i am going to|i ll|i will|i m|i am|i said|i told you to|(?:it s )?time to|gonna|to"

  private static func whole(_ core: String) -> NSRegularExpression {
    make("^(?:(?:\(polite)|\(asks)) )*(?:\(core))(?: (?:\(core)|\(polite)|\(asks)))*$")
  }
  private static let clear = whole(hangs)
  private static let sure = whole(hangs + "|" + byes)
  private static let any = whole(hangs + "|" + byes + "|" + farewells)
  private static let small = make("^(?:(?:\(polite)) ?)+$")
  /// “How do I pick up and hang up” and “text Sam to pack and hang up” are about something else.
  private static let tells = make(
    #"^(?:(?:ok|okay|please|can you|could you|and|then|so) )*(?:how|when|if|why|what|who|where|tell|say|write|type|remind|ask|text|message|email|reply|draft|don t|do not|never)\b"#)
  private static let joined =
    #"(?i),? (?:and|then|and then|and after that|after that)(?: (?:please|just|you can))? (?:hang up|(?:end|leave|stop|drop|close) (?:the|this|our) (?:phone )?call)(?: (?:the|this) (?:phone|call))?(?:,? (?:please|now|swoop|thanks|thank you|for me))*[.!?…]*$"#

  private static func make(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }
}
