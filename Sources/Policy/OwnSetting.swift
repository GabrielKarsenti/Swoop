import Foundation

/// Swoop's own switches, by the words people use for them. The names match the ones in its window.
public enum OwnSetting: String, CaseIterable, Sendable {
  case polish, journal, mic, macMic, mine, streaming, approve, quick, claude, yields, steps, spotlight
  case finds, looks, sees, pictures, typing, warm, phone, touch, login

  /// What it does, for Claude.
  public var about: String {
    switch self {
    case .polish: "clean up what I say to type"
    case .journal: "keep my history"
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
    case .login: "open Swoop when I log in"
    }
  }
  /// How somebody says it after “turn on”. Only clear ones: “turn on the mic” means something else.
  private var said: String {
    switch self {
    case .polish: "(?:dictation )?clean ?up(?: (?:of )?(?:my )?(?:dictation|dictations|what i dictate|what i say(?: to type)?))?"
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
    case .login: "(?:open(?:ing)?|start(?:ing)?|launch(?:ing)?) (?:swoop |yourself )?(?:at login|at startup|when i log in|when my mac starts)"
    }
  }
  public init?(name: String) {
    guard let found = Self.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) else { return nil }
    self = found
  }
  /// “Turn off quick actions”, “stop learning from my typing”. `text` went through `Rules.normal`.
  public static func parse(_ text: String) -> (setting: OwnSetting, on: Bool)? {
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
  public func fits(_ request: String, on: Bool = false) -> Bool {
    // Asking less from then on takes clear words of the person. A page that Swoop is reading could want that too.
    if self == .approve, on { return Self.asksLess(request) }
    let own = Set(Vault.tokens(request))
    let vague: Set<String> = ["swoop", "turn", "mac", "use", "like", "need", "with", "until", "while", "when", "what", "this", "harder", "request"]
    return !own.subtracting(vague).isDisjoint(with: Vault.tokens(about + " " + rawValue))
  }
}

extension OwnSetting {
  /// “Stop asking me to approve things”, “do it without asking me every time” or “turn auto-approve on”.
  static func asksLess(_ request: String) -> Bool {
    let no = "(?:stop|quit|don t|do not|never|no more|no need to|you don t (?:need|have) to|without)"
    let ending = "(?:to (?:approve|confirm|allow)|for (?:approval|permission|confirmation|my (?:ok|okay|yes|approval|permission))|before|every ?time|each time|all the time|so (?:much|often)|about (?:every|each|everything|all)|again|any ?more|first|from now on|for everything)"
    return Rules.normal(request).range(of: "\\bauto ?approv\\w*|\\b\(no) (?:always )?(?:ask|asking|bother|bothering) (?:me )?\(ending)\\b", options: .regularExpression) != nil
  }
}

/// How much Swoop does without asking, by name.
public enum OwnReach: String, CaseIterable, Sendable {
  case careful, standard, full
  /// `asksLess` when Swoop would ask less than now. Then it takes the name of that level, or words that can't mean
  /// anything else: “Ask Maya if she’s coming” on a page that wants more access has nothing to do with this.
  public func fits(_ request: String, asksLess: Bool) -> Bool {
    let said = Rules.normal(request)
    func has(_ pattern: String) -> Bool { said.range(of: pattern, options: .regularExpression) != nil }
    guard asksLess else { return has(#"\b(?:access|permissions?|careful|standard|ask(?:ing|s)?|allow(?:ed)?)\b"#) }
    let isOwn = has(#"\b(?:your|yourself|you|swoop)\b"#)
    if self == .full { return has(#"\b(?:full|complete|total|unlimited|all|every) (?:access|permissions?)\b|\baccess (?:to|level|mode)? ?(?:full|everything|all)\b"#) || isOwn && has(#"\b(?:do|allowed|allow|may|can)\b.*\b(?:everything|anything|whatever)\b"#) || OwnSetting.asksLess(request) }
    return has(#"\bstandard (?:access|mode|level|permissions?)\b|\b(?:access|mode|level|permissions?|yourself|swoop|back) (?:back )?(?:to |on |is )?(?:the )?standard\b"#) || OwnSetting.asksLess(request)
  }
}
