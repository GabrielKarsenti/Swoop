import Foundation

/// Swoop's own switches, by the words people use for them. The names match the ones in its window.
public enum OwnSetting: String, CaseIterable, Sendable {
  case fn, words, polish, names, journal, mic, macMic, mine, streaming, approve, quick, claude, yields, steps, spotlight
  case finds, looks, sees, pictures, typing, warm, phone, touch

  /// What it does, for Claude.
  public var about: String {
    switch self {
    case .fn: "dictate with the Fn key"
    case .words: "show my words while I dictate"
    case .polish: "clean up dictation"
    case .names: "spell names like the screen and learn my fixes"
    case .journal: "keep my dictation history"
    case .mic: "keep the mic on until I turn it off"
    case .macMic: "use the Mac's mic with Bluetooth headphones"
    case .mine: "listen only to my voice and leave out other people"
    case .streaming: "stream voice commands while I talk"
    case .approve: "auto-approve steps without asking"
    case .quick: "quick actions without a review"
    case .claude: "use my Claude plan for harder requests"
    case .yields: "wait while I use the mouse"
    case .steps: "show me each step before doing it"
    case .spotlight: "open apps with Spotlight"
    case .finds: "find answers online"
    case .looks: "look at my screen when needed"
    case .sees: "show Claude the window at every step"
    case .pictures: "remember what my apps look like"
    case .typing: "learn from my typing"
    case .warm: "keep models warm"
    case .phone: "let my iPhone and iPad reach this Mac"
    case .touch: "let me press this Mac's screen from my iPhone and iPad"
    }
  }
  /// How somebody says it after “turn on”. Only clear ones: “turn on the mic” means something else.
  private var said: String {
    switch self {
    case .fn: "(?:fn|function key) dictation|dictat(?:e|ing|ion) with (?:the )?(?:fn|function)(?: key)?"
    case .words: "(?:show(?:ing)? )?(?:my |the )?words while i(?: m)? (?:dictate|dictating|talk|talking)|(?:live words|word preview|dictation preview)"
    case .polish: "(?:dictation )?clean ?up(?: (?:of )?(?:my )?(?:dictation|dictations|what i dictate))?"
    case .names: "(?:name spelling|spell(?:ing)? names like the screen(?: and learn my fixes)?)"
    case .journal: "(?:keep(?:ing)? )?(?:my |the )?(?:dictation )?history"
    case .mic: "(?:keep(?:ing)? the mic on(?: until i turn it off)?|always on (?:mic|listening)|continuous listening)"
    case .macMic: "(?:us(?:e|ing) )?(?:the |my )?mac(?: s)? mic(?:rophone)? with (?:my )?(?:bluetooth )?headphones"
    case .mine: "(?:only listen(?:ing)?|listen(?:ing)? only) to (?:me|my voice)|voice (?:matching|recognition)"
    case .streaming: "(?:stream(?:ing)?(?: voice)? commands|voice streaming)"
    case .approve: "auto ?approv(?:e|al|ing)(?: supported actions)?"
    case .quick: "quick actions"
    case .claude: "us(?:e|ing) (?:my )?claude(?: plan)?(?: for harder requests)?"
    case .yields: "wait(?:ing)? (?:while i use|for) the mouse"
    case .steps: "show(?:ing)?(?: me)? (?:each|every) step(?: before doing it)?"
    case .spotlight: "open(?:ing)? apps with spotlight"
    case .finds: "(?:find(?:ing)?|look(?:ing)? up) answers online"
    case .looks: "look(?:ing)? at my screen(?: when needed)?"
    case .sees: "show(?:ing)? claude the window(?: at every step)?"
    case .pictures: "(?:remember(?:ing)? what my apps look like|picture memory)"
    case .typing: "learn(?:ing)? from my typing"
    case .warm: "keep(?:ing)? (?:the )?models warm(?: for 10 minutes)?"
    case .phone: "(?:(?:my )?(?:phone|iphone|ipad|iphone and ipad) access|let(?:ting)? my (?:iphone|ipad|iphone and ipad|phone) reach (?:this|my) mac)"
    case .touch: "(?:(?:screen )?touch(?:ing)?|press(?:ing)?(?: things)?(?: on)?(?: (?:this|my) mac(?: s)?(?: screen)?)?) from my (?:iphone|ipad|phone|iphone and ipad)"
    }
  }
  public init?(name: String) {
    guard let found = Self.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) else { return nil }
    self = found
  }
  /// “Turn off quick actions”, “stop learning from my typing”. `text` went through `Rules.normal`.
  static func parse(_ text: String) -> (setting: OwnSetting, on: Bool)? {
    let own = "(?:the |your |swoop s )?"
    let end = "(?: setting| option)?(?: in swoop| in your settings| for swoop)?(?: please| now)?$"
    for setting in allCases {
      let name = own + "(?:" + setting.said + ")"
      func says(_ shape: String) -> Bool { text.range(of: "^(?:please )?" + shape + end, options: .regularExpression) != nil }
      if says("(?:turn|switch) on " + name) || says("(?:turn|switch) " + name + " (?:back )?on") || says("(?:enable|start) " + name) { return (setting, true) }
      // This one is a request by itself.
      if setting == .mine, says(name) { return (setting, true) }
      if says("(?:turn|switch) off " + name) || says("(?:turn|switch) " + name + " off") || says("(?:disable|stop) " + name) { return (setting, false) }
    }
    if text.range(of: "^(?:please )?(?:listen to|hear) every(?:one|body)(?: again)?" + end, options: .regularExpression) != nil { return (.mine, false) }
    return nil
  }
  /// The request has something to do with this switch. A web page can't flip one by itself.
  public func fits(_ request: String) -> Bool {
    let own = Set(Vault.tokens(request))
    let vague: Set<String> = ["swoop", "turn", "mac", "use", "like", "need", "with", "until", "while", "when", "what", "this", "harder", "request"]
    return !own.subtracting(vague).isDisjoint(with: Vault.tokens(about + " " + rawValue))
  }
}

/// How much Swoop does without asking, by name.
public enum OwnReach: String, CaseIterable, Sendable {
  case careful, standard, full
  public static func fits(_ request: String) -> Bool {
    Rules.normal(request).range(of: #"\b(?:access|permissions?|careful|standard|ask(?:ing|s)?|allow(?:ed)?)\b"#, options: .regularExpression) != nil
  }
}
