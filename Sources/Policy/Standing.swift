import Foundation

/// Something Swoop keeps doing until the person ends it, whatever else they ask for and also after a restart.
public struct Standing: Codable, Equatable, Identifiable, Sendable {
  /// Who asks things on this Mac.
  public enum Asker: String, Codable, CaseIterable, Sendable {
    case claude, chatgpt, mac
    public var title: String { self == .claude ? "Claude" : self == .chatgpt ? "ChatGPT" : "macOS" }
  }
  /// One window, and what to look for in it.
  public struct Watch: Codable, Equatable, Sendable {
    public var wish: String
    public var then: String?
    public var bundle, app, window: String
    /// Every time, and not only the first.
    public var always: Bool
    public init(_ wish: String, then: String?, bundle: String, app: String, window: String, always: Bool) {
      (self.wish, self.then, self.bundle, self.app, self.window, self.always) = (wish, then, bundle, app, window, always)
    }
    public var place: String { app + (window.isEmpty || window == app ? "" : " — " + window.prefix(60)) }
  }
  public enum Job: Codable, Equatable, Sendable {
    /// Press the one-time yes on harmless questions. For macOS only for these apps.
    case approve(Asker, apps: [String])
    /// Say when it waits for the person.
    case alert(Asker)
    case watch(Watch)
  }
  public var id = UUID()
  public var job: Job
  public var began: Date
  /// When it last did something, and how often.
  public var last: Date?
  public var times = 0
  public init(_ job: Job, at now: Date) { (self.job, began) = (job, now) }

  public var title: String {
    switch job {
    case .approve(let asker, let apps): return asker == .mac ? "Approve macOS pop-ups for " + Self.list(apps) : "Approve what " + asker.title + " asks"
    case .alert(let asker): return "Tell you when " + asker.title + " waits for you"
    case .watch(let watch): return (watch.always ? "Every time: " : "") + watch.wish
    }
  }
  /// All of them in few words: the ones that only tell the person something are one sentence.
  public static func titles(_ all: [Standing]) -> [String] {
    let told = all.compactMap { if case .alert(let asker) = $0.job { asker.title } else { nil } }
    var isTold = false
    return all.compactMap { one in
      guard case .alert = one.job, told.count > 1 else { return one.title }
      defer { isTold = true }
      return isTold ? nil : "Tell you when " + told.dropLast().joined(separator: ", ") + " or " + told.last! + " waits for you"
    }
  }
  /// Two titles of the same window: “Inbox (3)” and “Inbox (12)”.
  public static func alike(_ one: String, _ other: String) -> Bool {
    func bare(_ title: String) -> String { title.lowercased().replacing(#/[\d.,()\[\]•*]+/#, with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    return bare(one).count > 2 && bare(one) == bare(other)
  }
  public static func list(_ names: [String]) -> String {
    names.count < 2 ? names.first ?? "" : names.dropLast().joined(separator: ", ") + " and " + names.last!
  }

  /// Stands for every app in a list of apps, also one that is installed later.
  public static let allApps = "All Apps"
  /// Whether the person picked this app, by itself or with all of them. An app without a name is never picked.
  public static func picks(_ apps: [String], _ name: String) -> Bool {
    let wanted = Rules.normal(name)
    return !wanted.isEmpty && apps.contains { $0 == allApps || Rules.normal($0) == wanted }
  }

  // MARK: Words

  public enum Wish: Equatable, Sendable {
    case approve([Asker], apps: [String])
    case alert([Asker])
    /// Not to say yes any more, for all of them when it is nil. `alerts` ends being told when these wait as well.
    case end([Asker]?, alerts: Bool)
    /// To say yes only for a while. Nothing here ends by itself, so the person has to know that first.
    case brief([Asker])
    case pause, goOn, report
    /// “Take me there”: to what waits for them.
    case show
    /// Swoop would say yes for the person from then on.
    public var approves: Bool { if case .approve = self { true } else { false } }
  }
  private static let askers: [(Asker, String)] = [
    (.claude, #"claude(?: code)?"#), (.chatgpt, #"chat ?gpt|codex"#), (.mac, #"mac ?os|(?:my |the )?mac(?!book)(?:'s own)?|system pop-?ups?|permission pop-?ups?"#),
  ]
  static func named(_ raw: String) -> [Asker] {
    // “… on my Mac” says where, and not that macOS's own pop-ups are meant.
    let isPlace = raw.range(of: #"\b(?:pop-?ups?|mac ?os)\b"#, options: .regularExpression) == nil
    let text = isPlace ? raw.replacingOccurrences(of: #" (?:on|at|from) (?:my|the|this) mac\b(?! ?book)"#, with: "", options: .regularExpression) : raw
    return askers.filter { text.range(of: "\\b(?:" + $0.1 + ")\\b", options: .regularExpression) != nil }.map(\.0)
  }
  /// Only the person's own words get here. Nothing on the screen and no other app can set this up.
  public static func parse(_ raw: String) -> Wish? {
    var text = raw.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    text = text.trimmingCharacters(in: CharacterSet(charactersIn: " .!?,"))
    guard text.count < 220 else { return nil }
    let polite = #"^(?:(?:(?:hey|ok|okay),? )?swoop(?: ?[,.:;!–—-]+)? |please |can you |could you |will you |would you |i want you to |i'd like you to )+"#
    text = text.replacingOccurrences(of: polite, with: "", options: .regularExpression).replacingOccurrences(of: #",? please$"#, with: "", options: .regularExpression)
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    if has(#"^(?:pause|hold|freeze) (?:everything|it all|all(?: of (?:it|that|them))?|all (?:the )?tasks|swoop)(?: (?:for now|for a (?:moment|minute|bit|while)))?$"#) { return .pause }
    if has(#"^(?:resume|unpause|continue|go on with|carry on with|restart) (?:everything|it all|all(?: of (?:it|that|them))?|all (?:the )?tasks|swoop)$|^(?:unpause|resume)$"#) { return .goOn }
    if has(#"^what(?:'s| is| are|'re) (?:you |swoop |all )?(?:doing|running|watching(?: over)?|working on|up to|going on)(?: (?:right )?now| at the moment| in the background)?$"#) { return .report }
    if has(#"^(?:take me there|go there|bring me there|(?:show|open|go to)(?: me)? (?:what(?:'s| is)? (?:waiting|waits)(?: for me)?|what needs me|what it (?:wants|asks)|the (?:question|request|one (?:that|who) (?:waits|is waiting))))$"#) { return .show }
    // “Don't ask me, approve everything ChatGPT asks”: only the second part says what to do, and that has to be clear on its own.
    if let start = text.range(of: #"^(?:don't|do not|stop|quit|no need to|you don't (?:need|have) to|never) (?:ask|bother|disturb)(?:ing)? me\b(?:[^,;.:]{0,30}[,;.:–—-]+ ?(?:(?:just|and|but|so|please|instead)[, ]+)*|(?: about (?:it|that|this|them|everything|anything))? (?:(?:and|so|but) )?just )(?=(?:always |automatically |auto ?-?)?(?:approve|allow|accept|say yes)\b)"#, options: .regularExpression),
      case .approve(let askers, let apps)? = parse(String(text[start.upperBound...])) { return .approve(askers, apps: apps) }
    if has("^" + lead + "(?:(?:" + stops + "|" + refuses + ") |(?:turn|switch) .{1,60} off(?: for .{1,30})?$)|^(?:auto ?-?approv\\w*|approvals?) off$") { return ending(text) }
    if isTheirs(text) { return .end(named(text).isEmpty ? nil : named(text), alerts: false) }
    // “From now on ChatGPT needs my okay.”
    if has("^" + lead + #"(?:always )?(?:everything |anything |whatever )?(?:claude(?: code)?|chat ?gpt|codex)(?: (?:asks|wants|does))?(?: always)? (?:needs?|has to (?:get|have)|must (?:get|have)|should (?:get|have)) my (?:ok|okay|yes|approval|permission|go-?ahead)(?: (?:again|first|now|from now on|every time|for everything|for anything))*$"#) { return .end(named(text), alerts: false) }
    // That is what it means anyway.
    text = text.replacingOccurrences(of: #",? until (?:i (?:say|tell you)(?: (?:to )?stop| so| otherwise)?|i stop (?:you|it)|further notice)$"#, with: "", options: .regularExpression)
    let who = named(text)
    let lasting = has(#"\bauto\b|\bauto-|\bautomatic(?:ally)?\b|\balways\b|\bkeep (?:on )?(?:approving|allowing|accepting|saying|watching|an eye)\b|\bcontinuously\b|\bconstantly\b|\bwhen ?ever\b|\bevery ?time\b|\bfrom now on\b|\bin the background\b|^(?:watch|observe|monitor)\b|^start (?:approving|allowing|accepting|saying yes)\b|\bcontinu(?:e|ing) (?:to (?:approve|allow|accept|say yes)|approving|allowing|accepting|saying yes)\b"#)
    // “Whenever ChatGPT asks for approval, say no” has only the noun in it.
    let verb = #"\b(?:approve|approving|allow(?:ing)?|accept(?:ing)?|say(?:ing)? yes)\b|^(?:turn on|switch on|enable|start) auto(?:matic)?[ -]?approvals?\b"#
    // “… while I'm away” and “… for the next ten minutes”.
    let limit = #",? (?:for (?:the next )?(?:\d+|an?|one|two|three|four|five|ten|fifteen|twenty|thirty|half an) (?:minutes?|mins?|hours?|days?)|while i(?:'m| am)? .{2,30}|(?:until|till) .{1,30}|(?:just |only )?(?:this |just |only )?(?:once|one time)|(?:for )?(?:today|tonight|this evening|this afternoon)(?: only)?)$"#
    if !who.isEmpty, has(verb), let found = text.range(of: limit, options: .regularExpression) {
      let rest = String(text[..<found.lowerBound])
      if isOrder(rest, lasting: lasting), isPlain(rest) { return .brief(who) }
    }
    if !who.isEmpty, has(verb), isOrder(text, lasting: lasting && !who.contains(.mac)), isPlain(text) {
      // “Approve everything ChatGPT asks” means from now on. For macOS it may mean the pop-ups that are open.
      let all = has(#"\b(?:everything|anything|whatever|all|things|stuff)\b"#) && !who.contains(.mac)
      // “Approve what ChatGPT asks” is what the switch is called. “Approve what ChatGPT is asking” is only about now.
      let names = #"(?:claude(?: code)?|chat ?gpt|codex)"#
      guard lasting || all || has("^(?:approve|allow|accept|say yes to) what \(names)(?:(?:,| and| or|, and|, or) \(names))* (?:asks?|wants?|needs?)(?: for| me| me for)?$") else { return nil }
      // “Approve macOS pop-ups for ChatGPT” is about the app that wants something, not about ChatGPT's own questions.
      if let start = text.range(of: apps, options: .regularExpression), who.contains(.mac) {
        let apps = String(text[start.upperBound...]).replacingOccurrences(of: #",? and |, ?"#, with: ",", options: .regularExpression).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
          .filter { !$0.isEmpty && !["me", "everything", "all apps", "every app", "my apps", "things"].contains($0) }
        if !apps.isEmpty { return .approve([.mac], apps: apps) }
      }
      return .approve(who, apps: [])
    }
    if !who.isEmpty, has(#"^(?:always )?(?:tell|alert|ping|notify|warn|remind) me |^let me know |^say (?:so|something) |^(?:watch|monitor|keep an eye on|keep watching|observe) "#) {
      let waits = #"\b(?:needs? (?:me|my|something|anything|an? |input|approval|permission|help)|(?:is |are )?wait(?:s|ing)\b|asks?\b|wants? (?:me|my|something|an? |approval|permission)|has a question|gets? stuck|is stuck|stops to ask)"#
      if has(waits) { return .alert(who) }
      // “Keep an eye on Claude” names no window and nothing to look for, so this is what it means.
      if has(#"^(?:watch|monitor|keep an eye on|keep watching|observe)(?: over)? (?:claude(?: code)?|chat ?gpt|codex|,|and|or| )+(?: for me| in the background| from now on)?$"#) { return .alert(who) }
    }
    return nil
  }
  private static let lead =
    "(?:(?:hey|hi|hello|ok|okay|and|but|now|just|so|well|wait|no|nah|yeah|yep|yup|yes|oh|um+|uh+|hmm+|right|alright|all right|actually|sorry|look|listen|please|swoop|stop|thanks(?: a lot| so much)?|thank you(?: so much| very much)?|great|good|nice|perfect|cool|fine|enough|never ?mind|hold on|hang on|hold up|(?:just )?(?:one|a) (?:sec|second|moment|minute)|(?:that's|thats|that is|it's|it is) (?:enough|it|all|fine|good|time to)|i'?m (?:back|here|home|awake|up|done|at my (?:desk|mac))(?: now| again)?|i am (?:back|here|home|awake)(?: now| again)?|i(?:'ve| have)? changed my mind|you can|you may|you should|you need to|you have to|you must|can you|could you|will you|would you|i think(?: that)?|i guess|i need you to|i'd like you to|i want you to|i said(?: to)?|i told you to|time to|let's|from now on)(?: ?[,.;:!–—-]+ ?| ))*"
  private static let stops = "stop|quit|end|cancel|disable|undo|pause|hold|suspend|no more|no longer|(?:turn|switch) off"
  private static let refuses =
    "(?:you |we )?(?:don't|do not|needn't|need not)(?: (?:need|have) to)?|never|(?:there(?:'s| is) )?no need to|(?:you )?(?:shouldn't|should not|mustn't|must not|may not)|you (?:can't|cannot|no longer (?:need|have) to)|you(?:'re| are) not (?:supposed|allowed|meant) to|i (?:don't|do not|didn't|no longer) (?:want|need) you(?: to)?|i (?:don't|do not|no longer) want(?= auto)|i (?:don't|do not) (?:need|want) (?:you )?any(?: more)?(?= auto)|i(?:'d| would) (?:rather|prefer(?: it)?(?: if)?) you (?:didn't|don't|not)"
  /// Behind these words stand the names of apps.
  private static let apps = #"\b(?:mac ?os|mac|pop-?ups?)(?:'s own)?(?: (?:pop-?ups?|questions|prompts|permissions?|requests))* (?:for|from|of|about) "#
  /// “Stop approving”, “turn auto-approve off”, “don't say yes to ChatGPT any more” or “stop watching Claude”. “Don't
  /// accept the one from Sam” is for the request that runs, and “stop watching” alone is for windows and timers.
  private static func ending(_ text: String) -> Wish? {
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    let who = named(text)
    // “You don't need to ask me before approving what ChatGPT asks” is about the asking.
    if has("^\(lead)(?:\(refuses)|\(stops)) (?:always |even )?(?:ask|check with|bother|prompt)(?:ing)? me\\b") { return nil }
    // “Don't stop approving what ChatGPT asks” wants it to go on.
    if has("^\(lead)(?:\(refuses)) (?:ever )?(?:stop|quit|end|cancel|disable|pause|(?:turn|switch)(?:ing)? off|(?:turn|switch) .{1,60} off)\\b") { return nil }
    // “Don't tell me when ChatGPT asks, just approve it” wants less of one and more of the other.
    if has(#"^(?:(?!approv|allow|accept|say(?:ing)? yes)[^,;.])+[,;.] ?(?:(?:just|and|but|so|please|instead)[, ]+)*(?:always |automatically |auto ?-?)?(?:approve|allow|accept|say yes)\b"#) { return nil }
    let yes = "(?:auto ?-?|automatic(?:ally)? )?(?:approv\\w*|accept\\w*|allow\\w*|say(?:ing)? yes|(?:press|click|hitt?|tapp?)(?:ing)? (?:yes|allow|approve|accept))"
    // “You shouldn't be approving …” and “don't automatically approve …”.
    let doing = "(?:be |go |keep |just |always )*(?:auto ?-?|automatically |automatic )?"
    let whom = "(?:me|every(?:one|body|thing)|any(?:one|body|thing)|them|both(?: of them)?|all(?: of them)?|all apps|any app)"
    let what = "(?:things?|stuff|everything|anything|pop-?ups?|questions|requests|for now|now|any ?more|again|automatically|by yourself|on your own|(?:for|to|from) \(whom))"
    if who.isEmpty {
      // Nobody is named, so it has to be about this and nothing else.
      let isPlain = has("^\(lead)(?:\(stops)) (?:(?:all|any|the|your|my|these|those) )*\(yes)(?: \(what))*$") || has("^\(lead)(?:turn|switch) (?:(?:all|the|your|my) )*\(yes) off$|^\(yes) off$")
        || has("^\(lead)(?:\(refuses)) \(yes)(?: to)? (?:things|everything|anything)(?: \(what))*$|^\(lead)(?:\(refuses)) \(yes)(?: \(whom))* (?:any ?more|automatically|by yourself|on your own)$")
      if isPlain { return .end(nil, alerts: false) }
      // “Stop approving right now” or “don't approve anything until I'm back”: whatever else is said behind it, this much
      // is clear. A yes too many is worse than one that ends too early.
      let auto = "(?:auto ?-?|automatic(?:ally)? |standing )?", all = "(?:(?:it )?with )?(?:(?:all|any|the|your|my|these|those|doing|giving) )*"
      // Pull requests, invoices and calls are approved elsewhere.
      let other = "(?: to)?(?: [\\w'’]+){0,3} (?:(?:pull|merge|friend|follow(?:er)?|join|leave|vacation|off) requests?|prs?|invoices?|expenses?|comments?|posts?|photos?|followers?|members?|calls?|cookies?)\\b"
      let about = "(?:anything|everything|things|stuff|commands?|its|any ?more|more|for me|automatically|by yourself|on your own|again|until|right|now|today|without|whatever|what)"
      return has("^\(lead)(?:\(stops)) \(all)\(auto)(?:(?:approving|saying yes)(?!\(other))|approvals?(?: mode)?(?=$| (?:for|until|now|right|please|you|today)\\b)|(?:allowing|accepting)(?= (?:it|that|this|all|\(about))\\b))")
        || has("^\(lead)(?:\(refuses)) \(doing)(?:approv(?:e|ing)|say(?:ing)? yes|allow(?:ing)?|accept(?:ing)?)(?: to)?(?:$| \(about)\\b)")
        || has("^\(lead)(?:\(refuses)) (?:auto ?-?|automatic )approvals?(?=$| (?:for|until|now|right|please|today|any ?more|again)\\b)") ? .end(nil, alerts: false) : nil
    }
    // Whatever else is said behind it, this much is clear.
    if has("^\(lead)(?:\(stops)) (?:(?:all|the|your|my|these|those) )*\(yes)\\b") { return .end(who, alerts: false) }
    // “Don't approve anything for ChatGPT until I'm back” as well.
    let names = "(?:chat ?gpt|codex|claude(?: code)?)"
    if has("^\(lead)(?:\(refuses)) \(doing)(?:approv(?:e|ing)|say(?:ing)? yes)(?: to)? (?:anything|everything|whatever|what|things|stuff|\(names))\\b") { return .end(who, alerts: false) }
    // “Don't allow ChatGPT to use my microphone” is about something else.
    if has("^\(lead)(?:\(refuses)) \(doing)(?:allow|accept)(?:ing)? (?:(?:anything|everything|whatever|what|all)(?: that)? \(names)|\(names)(?:'s)? (?:requests?|questions?|prompts?|everything|anything))\\b") { return .end(who, alerts: false) }
    // “Don't let ChatGPT do anything without me.” Without the last words it may be about the microphone.
    if has("^\(lead)(?:\(refuses)|\(stops)) let(?:ting)? \(names)(?:,? (?:and|or) \(names))* (?:just )?(?:do|run|use|change|touch|go ahead|act|decide|have|get|start)\\b.*\\b(?:without (?:me|asking|my)|on (?:its|their) own|by (?:itself|themselves)|(?:whatever|what|anything|everything) (?:it|they) (?:wants?|likes?|asks?))\\b") { return .end(who, alerts: false) }
    guard isKnown(text) else { return nil }
    let isRefusal = has("^\(lead)(?:\(refuses)) ")
    if has(#"\b(?:watch(?:ing)?|monitor(?:ing)?|observ(?:e|ing)|telling me|tell me|alert(?:ing)? me|letting me know|let me know|notify(?:ing)? me|alerts?|keeping an eye)\b"#) { return .end(who, alerts: true) }
    guard has("\\b" + yes) || has(#"\banswer(?:ing)?\b"#) else { return nil }
    let isAny = has(#"\b(?:anything|everything|whatever|all|asks?|asking|questions?|requests?|prompts?|pop-?ups?|things|stuff|any ?more|automatically|yourself|own)\b"#)
    return !isRefusal || isAny || !has(#"\b(?:it|this|that|these|those|one|them)\b"#) ? .end(who, alerts: false) : nil
  }
  /// “I'll approve what ChatGPT asks myself”, “leave Codex's questions to me” or “ask me again before approving”: they
  /// want to decide it themself again.
  private static func isTheirs(_ text: String) -> Bool {
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    let about = #"\b(?:approv\w*|allow\w*|accept\w*|say(?:ing)? yes|decide|asks?|asking|questions?|requests?|prompts?|wants?|needs?)\b"#
    guard isKnown(text), has("^\(lead)(?:always |again )*(?:i'll|i will|i want to|i'd rather|let me|leave|ask me|go back to asking)\\b") else { return false }
    let start = has("^\(lead)(?:always |again )*(?:ask me|go back to asking)\\b")
    if named(text).isEmpty { return start && has(#"\bbefore (?:you )?(?:approv|allow|accept|saying yes|say yes)"#) }
    return has(about) && (start || has(#"\b(?:myself|to me|let me (?:decide|approve|answer|say))\b"#))
  }
  /// Only words that an order to say yes is made of. “Always deny what ChatGPT asks” and “… for the next ten minutes”
  /// have one more, and then it means something else.
  private static func isPlain(_ text: String) -> Bool {
    let own = text.range(of: apps, options: .regularExpression).map { text[..<$0.upperBound] } ?? text[...]
    return own.split(whereSeparator: { !$0.isLetter }).allSatisfy { plain.contains(String($0)) }
  }
  private static func isKnown(_ text: String) -> Bool {
    text.split(whereSeparator: { !$0.isLetter }).allSatisfy { plain.contains(String($0)) || ended.contains(String($0)) }
  }
  private static let plain = Set(
    "and then also now just so ok okay yes auto automatic automatically always keep continue continuously constantly from on in the background watch observe monitor when whenever ever any each every time if for claude code chatgpt chat gpt codex mac macos os my approve approving approval approvals allow allowing accept accepting say saying start go make sure be turn switch enable everything anything whatever all things stuff what it its that me to of or s asks ask asking wants want needs need questions question requests request prompts prompt permission permissions pop ups up popups popup system something harmless you an eye run safe command commands watching observing monitoring"
      .split(separator: " ").map(String.init))
  /// What sentences that end it have besides.
  private static let ended = Set(
    "stop quit end cancel disable undo pause hold suspend no more don t do not never i ll will off hey can your these those a at is are has have had gets get stuck wait waits waiting watching monitoring observing must mustn should shouldn need needn supposed didn over tell telling alert alerting alerts let letting know notify notifying keeping input help anymore again longer yourself own by with please right thanks thank approved approves accepted accepts allowed allows says pressing clicking hitting press click tapping leave back myself decide first before about answer answering rather d handle deal may"
      .split(separator: " ").map(String.init))
  /// Whether a sentence tells Swoop to say yes to what somebody asks. “Did you approve anything for ChatGPT?”, “don't
  /// approve anything”, “tell ChatGPT to accept all changes” and “accept everything in the Codex diff” have the same
  /// words in them.
  private static func isOrder(_ text: String, lasting: Bool) -> Bool {
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    let yes = "(?:approv|allow|accept|say yes)", names = "(?:claude(?: code)?|chat ?gpt|codex|mac ?os|(?:my |the )?mac)"
    guard !has(#"\b(?:not|nothing|never|without|before|unless|until|except|remind|from approving)\b|n't\b"#),
      // “Always ask me what to approve” and “always say what you approve”.
      !has(#"\b(?:ask|prompt)(?:ing)? (?:me|us|to)\b|\bto (?:ask|start|request|prompt)\b|\bsay(?:ing)?\b(?! yes\b)"#),
      // “Allow ChatGPT to run in the background” is a switch of macOS. “… to run commands” is about what it asks.
      !has("\\b(?:allow|accept|approve)(?:ing)? \(names)(?:,? (?:and|or) \(names))*(?: always| automatically)? (?:(?:always |automatically )?in the background\\b|to (?!(?:always |automatically |just |keep )*run (?:(?:its|the|all|any|safe|harmless|every) )*(?:commands?|things|stuff|everything|anything|whatever|what|it)\\b))"),
      // “Whenever ChatGPT needs something, ask” wants to be asked, and “if you approve …” is about what they saw.
      !has(#"(?:^|[,;:.–—-] ?|\b(?:then|and|always|please|or|but|just|first|also) )ask\b|\b(?:if|when(?:ever)?|every ?time|each time|any ?time|once) you\b"#),
      // “Anything that needs approving” only names what it is about. “Keep approving” is an order.
      has(#"\b(?:approve|allow|accept|say yes|turn on|switch on|enable)\b|\b(?:keep(?: on)?|continue|start|begin|go on|carry on|resume)(?: with)? (?:.{1,60} (?:and|or) )?(?:(?:always|just|auto|automatically) |auto-)*(?:approving|allowing|accepting|saying yes)\b|\bstart auto"#),
      // “Watch ChatGPT for commands to approve” and “make sure it asks to approve things” leave the yes to them.
      !has(#"(?<!\bsure |\bcontinue |\bstart |\byou )\bto (?:\w+ )?(?:approve|allow|accept|say yes)\b"#),
      has(
        "^(?:(?:and|then|also|now|just|so|ok|okay|yes)[, ]+)*(?:auto|always|keep|continu|constantly|from now on|in the background|watch|observe|monitor|when|any ?time|each time|every ?time|if|for \(names)|approv|allow|accept|say|start|go on|make sure|be sure|turn on|switch on|enable)"),
      // Somebody else would say it: “let me approve it”, “it asks me to accept the terms”.
      !has("\\b(?:me|us|i|we)(?: (?:to|can|could|should|may|might|will|would|must|have to|want to|need to|always|already|usually|often|just|then))* \(yes)|\\b(?:it|\(names)) to (?:\\w+ )?\(yes)")
    else { return false }
    // It has to be about a question, or end with who asks, unless it says that it goes on.
    return lasting || has(#"\b(?:asks?|asking|asked|questions?|requests?|prompts?|wants?|needs?|permissions?|pop-?ups?|things|stuff|commands?)\b"#)
      || has("\\b(?:approv\\w*|allow\\w*|accept\\w*|yes)(?: (?:everything|anything|all))?(?: (?:to|for|from|of))? (?:\(names)(?:,? (?:and|or) |, )?)+(?: for me| from now on| automatically)*$")
  }
  /// Who a request is about. Nil when it names nobody, and then it is about all of them.
  public static func askers(in request: String) -> [Asker]? {
    let who = named(request.lowercased().replacingOccurrences(of: "’", with: "'"))
    return who.isEmpty ? nil : who
  }
  /// “Every time”, “keep”, “from now on”: more than once.
  public static func lasts(_ text: String) -> Bool {
    text.lowercased().range(of: #"\b(?:every ?time|each time|when ?ever|always|keep(?: on)?|from now on|continuously|constantly|any ?time|all the time|every (?:new|single))\b"#, options: .regularExpression) != nil
  }
  /// “After that, open Notes”: something to do once the running request is over.
  public static func next(_ raw: String) -> String? {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let found = text.wholeMatch(of: #/(?i)(?:and |then |ok(?:ay)?,? )?(?:after (?:that|this)|afterwards?|when (?:you['’]?re|you are|that['’]?s|that is|this is|it['’]?s) (?:done|finished|ready)(?: with (?:that|this|it))?|once (?:you['’]?re|you are|that['’]?s|that is|it['’]?s) (?:done|finished)(?: with (?:that|this|it))?|next up|add to (?:the|your) (?:queue|list)|queue(?: up)?)[,:]? (.+)/#) else { return nil }
    let rest = String(found.1).trimmingCharacters(in: .whitespaces)
    return rest.count < 3 ? nil : rest.prefix(1).uppercased() + rest.dropFirst()
  }
}
