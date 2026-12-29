import Foundation

/// The battery, as the phone shows it.
public struct PowerState: Equatable, Sendable {
  /// In percent. Nil without a battery.
  public var battery: Int?
  public var isCharging: Bool
  public init(battery: Int?, isCharging: Bool) { (self.battery, self.isCharging) = (battery, isCharging) }
}

/// Noctal's windows. `controls` is what a click on the moon shows.
public enum NoctalWindow: Equatable, Sendable { case settings, usage, chats, phone, controls }

/// “Keep my Mac awake for two hours”, “let my Mac sleep”, “lock my Mac”.
public enum AwakeWish: Equatable, Sendable {
  case keep(AwakeRule)
  case allow, sleep, lock
  /// “Turn on Noctal until 6 pm”. Without a rule it goes by the last one.
  case noctal(Bool, AwakeRule?)
  /// “Open Noctal”, “show me Noctal's usage”. Nil is Swoop's own page, which has all of it.
  case open(NoctalWindow?)
  /// “Is Noctal on?”, “how long does my Mac stay awake?”
  case ask
  private static let noctal = "noctal"
  private static let windows: [(words: String, window: NoctalWindow)] = [
    ("settings?|preferences|options", .settings), ("(?:token )?usage|tokens|costs|stats|statistics|analytics|dashboard", .usage),
    ("chats?|conversations", .chats), ("(?:for )?(?:my |the )?i?phone|(?:i?phone )?(?:pairing )?code|pairing", .phone),
  ]

  private static let mac = "(?:(?:my |the |this )?(?:mac|macbook|computer|laptop)|it)"
  public static func parse(_ raw: String, at now: Date = Date(), in calendar: Calendar = .current) -> AwakeWish? {
    guard raw.count <= 200 else { return nil }
    let text = SplitNames.noctal(raw, commanding: true).lowercased().replacingOccurrences(of: "’", with: "'").trimmingCharacters(in: CharacterSet(charactersIn: " \n.!?"))
    guard text.count <= 160 else { return nil }
    func match(_ shape: String) -> [String]? {
      guard let finder = try? NSRegularExpression(pattern: "^(?:(?:please|can you|could you|hey|ok|okay|swoop),? )*" + shape + "(?: please| now)?$"),
        let found = finder.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
      else { return nil }
      return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
    if let parts = match(#"(?:(?:turn|switch) (on|off) \#(noctal)|(?:turn|switch) \#(noctal) (on|off)|(start|stop) \#(noctal)|(keep) \#(noctal) (?:on|running))((?: (?:for|until|till|while) .+?)?(?:,? (?:and )?then .+?)?)"#) {
      let isOn = !["off", "stop"].contains(parts[0] + parts[1] + parts[2] + parts[3])
      if parts[4].isEmpty { return .noctal(isOn, nil) }
      guard isOn, case .keep(let rule) = parse("keep my mac awake" + parts[4], at: now, in: calendar) else { return nil }
      return .noctal(true, rule)
    }
    // It was an app of its own once.
    if match("(?:quit|exit|close) \(noctal)") != nil { return .noctal(false, nil) }
    let ask = "(?:open|show|launch|go to|bring up|pull up)(?: me)?(?: up)? (?:the |my )?"
    if match(ask + noctal + "(?: app| window| page| controls)?") != nil { return .open(nil) }
    if match("pair \(noctal)(?: with (?:my |the )?i?phone)?") != nil { return .open(.phone) }
    for (words, window) in windows
    where match(ask + noctal + "(?:'?s)? (?:\(words))(?: window| page)?") != nil || match(ask + "(?:\(words)) (?:for|of|in|from) \(noctal)") != nil { return .open(window) }
    // “It” alone could be anything, so the other wishes need the Mac by name.
    let named = mac.replacingOccurrences(of: "|it)", with: ")")
    let asks = [
      "(?:what )?is \(noctal) (?:still )?(?:on|off|running|active)|what(?:'s| is) \(noctal) (?:doing|up to)",
      "(?:how long|until when|till when|when) (?:does|will|is) \(noctal) (?:(?:stay(?:ing)?|be) on|on|run(?:ning)?|stop(?:ping)?|end(?:ing)?|turn(?:ing)? off)",
      "(?:is|will) \(named) (?:still |be |being )*(?:stay(?:ing)?|kept|still) awake|(?:are you|is swoop) (?:still )?keeping \(named) awake",
      "(?:how long|until when|till when) (?:does|will|is) \(named) (?:stay(?:ing)?|be|kept) awake",
    ]
    if asks.contains(where: { match("(?:\($0))(?: for| until)?(?: right)?") != nil }) { return .ask }
    if match("(?:put " + named + " to sleep|(?:make|let) " + named + " (?:go to )?sleep right now|sleep " + named + ")") != nil { return .sleep }
    if match("lock " + named) != nil || match("lock (?:my |the )?screen") != nil { return .lock }
    if match("(?:let " + named + " (?:go to )?sleep(?: again)?|(?:stop|don't|do not) keep(?:ing)? " + named + " (?:awake|on|up)|" + named + " (?:can|may) sleep(?: again)?)") != nil { return .allow }
    guard let parts = match(
      "(?:keep " + named + " (?:awake|on|up|running)|(?:don't|do not) let " + named + " (?:go to |fall a)?sleep|stop " + named + " from (?:sleeping|going to sleep))"
        + #"(?: (for|until|till|while) (.+?))?(,? (?:and )?then (?:put it to sleep|let it sleep|sleep))?"#)
    else { return nil }
    var rule = AwakeRule(thenSleep: !parts[2].isEmpty)
    if parts[0].isEmpty { return .keep(rule) }
    if parts[0] == "for" {
      guard let when = Later.wait(parts[1]) else { return nil }
      rule.until = when.date(from: now, in: calendar)
    } else if parts[1].range(of: #"^(?:claude|codex|they|the agents?|the chats?|both)(?: (?:and|or) (?:claude|codex))?(?: code)? (?:is|are|'re|isn't|has|have)? ?(?:all )?(?:done|finished|finish|finishes|stopped?|idle|ready|working|busy|running)$"#, options: .regularExpression) != nil
      || parts[1].range(of: #"^(?:claude|codex)(?: (?:and|or) (?:claude|codex))? (?:finish(?:es)?|works?|runs?|stops?)$"#, options: .regularExpression) != nil
    {
      rule.whenDone = true
    } else if parts[0] != "while", ["i turn it off", "i say so", "i stop it", "i say stop"].contains(parts[1]) {
    } else {
      guard parts[0] != "while", let when = Later.clock("at " + parts[1]) else { return nil }
      rule.until = when.date(from: now, in: calendar)
    }
    return .keep(rule)
  }
}

extension AwakeWish {
  /// Whether the words are about the Mac staying awake or sleeping, anywhere in a longer request.
  public static func isNamed(in said: String) -> Bool {
    namesNoctal(in: said) || mayNameNoctal(in: said) || said.range(of: #"\b(?:a?wake|a?sleep|sleeping|stay(?:s|ing)? (?:on|up)|keep (?:it|this|the \w+|my \w+) (?:on|up|running)|over ?night|all night)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }
  public static func namesNoctal(in said: String) -> Bool {
    SplitNames.noctal(said, commanding: true).range(of: #"\bnoctal\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }
  /// “Turn off nightfall”, “is Nicole on?”: what they say to Noctal, with something in its place that sounds a little like it.
  /// That is only a guess, so it changes none of their words. Whoever thinks about them is told of it.
  public static func mayNameNoctal(in said: String) -> Bool {
    let name = #"(?!new\b)k?n\p{L}*(?:[ -]\p{L}{1,6})?(?<=l|le)"#
    let shapes = [
      "(?:turn|switch)(?:ing)? (?:on|off) \(name)\\b", "(?:turn|switch|keep) \(name) (?:on|off|running)\\b", "is \(name) (?:still )?(?:on|off|running|active)\\b",
      "(?:how long|until when|till when|when) (?:does|will|is) \(name) (?:stay|be|on|run|stop|end|turn)",
      "(?:open|show|launch|bring up|pull up)(?: me)?(?: the| my)? \(name)(?:['’]s)?(?: (?:settings|usage|chats|app))?\\s*(?:$|[.!?,])",
    ]
    return said.range(of: "\\b(?:" + shapes.joined(separator: "|") + ")", options: [.regularExpression, .caseInsensitive]) != nil
  }
  /// “Unlock my Mac”, from the phone. It needs the person's password, so it isn't a wish like the others.
  public static func unlocks(_ raw: String) -> Bool {
    raw.range(of: #"^\s*(?:(?:please|can you|could you|hey|swoop),? )*unlock (?:(?:my |the |this )?(?:mac|macbook|computer|laptop)|(?:my |the )screen)(?: please| now)?[.!?\s]*$"#, options: [.regularExpression, .caseInsensitive]) != nil
  }
}

/// Whether somebody has to type the Mac's password.
public enum LockState {
  /// `session` is what macOS says about the person's login and `console` whether the whole Mac is
  /// locked. macOS 27 sometimes leaves the lock out of the first one.
  public static func isLocked(session: [String: Any]?, console: Bool?) -> Bool {
    guard let session else { return true }
    if session["CGSSessionScreenIsLocked"] as? Bool == true || console == true { return true }
    return session["kCGSSessionOnConsoleKey"] as? Bool == false
  }
}

/// How often a wrong password may come from a phone. macOS itself locks for good after ten.
public struct UnlockTries: Equatable, Sendable {
  public static let limit = 5
  public private(set) var wrong = 0
  public init() {}
  public var isOver: Bool { wrong >= Self.limit }
  public mutating func missed() { wrong += 1 }
  public mutating func opened() { wrong = 0 }
}
