import Foundation

public enum Intent: Equatable, Sendable {
  case app(String)
  case action(SwoopAction)
  case press(String)
  /// Something in the front app. Answered as a question when nothing there matches.
  case within(String)
  case focus(String)
  /// A keyboard shortcut the user named, such as “press Command N”.
  case key(Key)
  case guide(String)
  case selected(String, replace: Bool)
  case readWindow(String)
  case question(String)
  case plan(String)
  /// Find the text box, then type these exact words. Empty while the user is still talking.
  case write(String, field: String?)
  /// Type a password the person saved, called this. Empty for the one that belongs to the page or app in front.
  case password(String)
  /// Come up with the text on this Mac, then put it in the box.
  case draft(String, field: String?)
  case bookmark(String)
  /// Go and look for the answer, starting from a place that is likely to have it.
  case find(String)
  /// Work it out step by step, looking at the screen in between.
  case pursue(String)
  case insight(Insight)
  /// Press something in an app without bringing it forward.
  case backstage(Backstage)
  case later(Later)
}

public struct RoutingError: LocalizedError {
  public let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

public enum Router {
  public static let limit = 12
  // A literal consumes the rest of the utterance. This keeps dictation and quoted
  // prose, including the word “then”, out of the command parser.
  private static let literals = ["type ", "insert ", "dictate ", "write here ", "type this "]
  private static let search = [
    "search the web for ", "search online for ", "google ", "search google for ",
  ]
  private static let openers = ["open ", "switch to ", "launch ", "bring up ", "pull up ", "show "]
  private static let visits = ["visit ", "go to ", "open website ", "navigate to "]
  /// Before Claude, ChatGPT or Codex, all of these mean the app. “Visit” still means the website.
  private static let brings = openers + [
    "open up ", "go to ", "go into ", "go back to ", "go over to ", "switch back to ", "switch over to ", "navigate to ", "take me to ",
    "take me back to ", "get me to ", "show me ", "start ", "start up ",
  ]
  static let chain = try! NSRegularExpression(
    pattern: #"(?i)(?:,\s*|\s+)(?:and\s+then|then|and)\s+"#)
  private static let spokenChain = try! NSRegularExpression(
    pattern: #"(?i)(?:,\s*|\s+)(?:and\s+then|then|than|and)\s+"#)
  // Commands that name a control rather than ask something.
  static let controls: Set<String> = [
    "compose", "select", "choose", "toggle", "expand", "collapse", "play", "pause", "mute",
    "unmute", "archive", "star", "unstar", "mark", "check", "uncheck", "start", "turn", "sort",
    "filter", "view", "create", "add",
  ]
  private static func trimmed(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines)
  }
  private static func after(_ prefixes: [String], _ raw: String) -> String? {
    for prefix in prefixes where raw.lowercased().hasPrefix(prefix) {
      let value = trimmed(String(raw.dropFirst(prefix.count)))
      return value.isEmpty ? nil : value
    }
    return nil
  }
  private static func stripped(_ raw: String) -> String {
    var text = trimmed(raw)
    var before = ""
    while before != text {
      before = text
      for prefix in fillers { if let body = after([prefix], text) { text = body } }
    }
    return text
  }
  private static let fillers = [
    "hey swoop ", "hey swoop, ", "swoop ", "swoop, ", "can you ", "could you ", "please ", "okay ",
    "okay, ", "ok ", "ok, ", "so ", "um ", "uh ", "alright ", "alright, ", "now ", "let's ",
    "i want you to ", "i need you to ", "i'd like you to ", "go ahead and ", "hey ", "hey, ",
    "um, ", "uh, ", "so, ", "now, ", "would you ", "will you ", "can you just ", "just ", "yo ",
    "please, ", "actually ", "actually, ", "and ", "then ",
  ]
  /// “a new chat in Claude” names something inside an app.
  public static func split(_ name: String) -> (thing: String, app: String)? {
    for word in [" in ", " on ", " inside ", " from "] {
      guard let cut = name.range(of: word, options: [.caseInsensitive, .backwards]) else { continue }
      let thing = trimmed(String(name[..<cut.lowerBound]))
      let app = Sites.name(String(name[cut.upperBound...]))
      if !thing.isEmpty, !app.isEmpty { return (thing, app) }
    }
    return nil
  }
  /// Repeat the last simple step: “again”, “a little more”.
  public static func repeats(_ text: String) -> Bool {
    [
      "again", "do it again", "do that again", "one more time", "more", "a little more",
      "a bit more", "keep going", "repeat", "repeat that", "once more",
    ].contains(Rules.normal(text))
  }
  /// “in Claude” before dictated text means opening Claude.
  static func place(_ raw: String) -> String {
    after(["in ", "inside ", "on "], raw).map { "open " + $0 } ?? raw
  }
  private static let verbs: Set<String> = [
    "open", "switch", "launch", "bring", "show", "scroll", "page", "move", "snap", "tile",
    "center", "maximize", "restore", "fill", "put", "press", "click", "focus", "highlight",
    "type", "insert", "dictate", "write", "navigate", "visit", "go", "search", "google",
    "zoom", "new", "next", "previous", "reload", "refresh", "hide", "find", "copy",
    "select", "undo", "redo", "summarize", "explain", "rewrite", "ask", "back", "forward",
    "draft", "close", "start", "pull",
  ]
  /// “open Chrome and how many tabs are open”: a question may follow a command.
  static func asks(_ text: String) -> Bool {
    let words = Rules.normal(text).split(separator: " ").prefix(2).map(String.init)
    guard words.count == 2 else { return false }
    return [
      "what", "whats", "how", "who", "whos", "when", "where", "wheres", "why", "which",
    ].contains(words[0].replacingOccurrences(of: "'", with: ""))
      || ["is there", "are there", "do i", "did i", "am i", "do you", "can you"]
        .contains(words.joined(separator: " "))
  }
  /// Steps already complete in unfinished speech: each is followed by “then” or “and” and
  /// the beginning of another command.
  static func finished(_ partial: String) -> [Intent] {
    var text = stripped(Spoken.fix(partial))
    var steps = [Intent]()
    while !consumesTail(text), steps.count < limit {
      let range = NSRange(text.startIndex..., in: text)
      guard let separator = spokenChain.firstMatch(in: text, range: range),
        let cut = Range(separator.range, in: text)
      else { break }
      let right = stripped(String(text[cut.upperBound...]))
      let next = right.split(separator: " ").first.map { $0.lowercased() } ?? ""
      guard
        verbs.contains(next) || controls.contains(next) || Spoken.writes.contains(next)
          || asks(right),
        let step = try? single(trimmed(String(text[..<cut.lowerBound])))
      else { break }
      steps.append(step)
      text = right
    }
    return steps
  }
  private static let asks: Set<String> = [
    "what", "what's", "who", "who's", "where", "where's", "when", "when's", "why", "how", "how's",
    "which", "whose", "is", "are", "am", "was", "were", "do", "does", "did", "can", "could", "will",
    "would", "should", "tell", "explain", "describe", "give", "summarize", "translate", "define",
    "calculate", "compare", "list", "help", "write", "draft", "make", "find", "check", "look",
    "ask", "read", "solve", "name", "suggest", "recommend", "remember", "learn", "forget", "no",
  ]
  /// While the mic stays on, tell a request from talk in the room.
  public static func addressed(_ raw: String) -> Bool {
    let text = raw.lowercased()
    if text.contains("swoop") || Feedback.parse(raw) != nil || isOwn(raw) { return true }
    guard let steps = try? route(raw, spoken: true) else { return true }
    guard steps.count == 1, case .question(let question) = steps[0] else { return true }
    let words = question.lowercased().replacingOccurrences(of: "’", with: "'").split(separator: " ")
    return words.count > 1 && asks.contains(String(words[0]))
  }
  /// What nobody says to another person: a reminder with a time, “keep my Mac awake”, “approve what ChatGPT asks”,
  /// “reply to Maya that …”. “Text me when you’re home” is for somebody else, and so is anything that can't be taken back.
  private static func isOwn(_ raw: String) -> Bool {
    let text = Rules.normal(raw)
    func has(_ pattern: String) -> Bool { text.range(of: "^(?:please |can you |could you )*(?:" + pattern + ")", options: .regularExpression) != nil }
    switch Standing.parse(raw) {
    case .approve, .brief, .alert, .report, .show: return true
    default: break
    }
    let someone = #"(?!(?:me|us|him|her|them|it|you|my|your|this|that)\b)[a-z]+"#
    if OwnSetting.parse(raw) != nil || Spelling.parse(raw) != nil { return true }
    return Later.parse(raw) != nil || has(#"in (?:the )?[a-z][a-z ]{1,24} (?:run|type) |chat with [a-z]|ask me before (?:each|every)\b|only listen to (?:me|my voice)\b"#) || AwakeWish.parse(raw) != nil && has(#".*\b(?:mac|macbook|computer|screen|display|laptop)\b"#)
      || has(#"(?:clear|empty) the queue$|walk me through\b|(?:reorganize|shorten|reword|proofread) (?:this|my|the)\b"#)
      || has("(?:reply|respond|write back) to " + someone + #"(?: [a-z]+)?(?:$| (?:that|and|with|saying)\b)"#) || has("(?:text|email|message) " + someone + #"(?: [a-z]+)? (?:that|about|and|saying)\b"#)
  }
  static func consumesTail(_ text: String) -> Bool {
    after(literals + search + ["rewrite selection ", "rewrite the selection ", "ask "], text) != nil
  }

  /// A question that needs a picture of the front window. Others skip it to stay fast.
  public static func aboutScreen(_ raw: String) -> Bool {
    let text = " " + Rules.normal(raw) + " "
    if [
      " my screen ", " the screen ", " on screen ", " looking at ", " do you see ", " can you see ",
      " in front of me ", " what is this ", " what s this ", " what does this ", " explain this ",
      " help me with this ", " read this ", " solve this ", " answer this ", " look at ",
    ].contains(where: text.contains) {
      return true
    }
    return [
      "page", "window", "email", "error", "message", "picture", "image", "photo", "chart", "graph",
      "problem", "question", "code", "site", "website", "app", "video", "document", "pdf", "tab",
      "button", "table", "form",
    ].contains(where: { text.contains(" this " + $0 + " ") })
  }

  private static func layout(_ input: String) throws -> [Intent]? {
    let phrase = Rules.normal(input)
    guard let names = after(["open ", "put ", "arrange ", "show ", "place ", "tile "], phrase),
      names.hasSuffix(" side by side")
    else { return nil }
    let pair = String(names.dropLast(" side by side".count)).components(separatedBy: " and ")
    guard pair.count == 2, pair[0] != pair[1],
      pair.allSatisfy({ !$0.isEmpty && $0.count <= 64 && !$0.contains(" then ") })
    else {
      throw RoutingError("Name two different apps for a side-by-side layout.")
    }
    func open(_ app: String) -> Intent {
      if let known = Rules.direct("open " + app) { return .action(known) }
      return .app(app)
    }
    return [open(pair[0]), .action(.tile("left")), open(pair[1]), .action(.tile("right"))]
  }

  public static func route(_ raw: String, spoken: Bool = false) throws -> [Intent] {
    var text = stripped(raw)
    if spoken, !consumesTail(text) { text = stripped(Spoken.fix(text)) }
    guard !text.isEmpty, text.count <= 4000 else {
      throw RoutingError("Use 1 to 4,000 characters.")
    }
    if let layout = try layout(text) { return layout }
    if !consumesTail(text), let quiet = Backstage.parse(text) { return [.backstage(quiet)] }
    if let bookmark = bookmark(text) { return [bookmark] }
    if let steps = try password(text, spoken: spoken) { return steps }
    if let fill = Access.fill(text) {
      return [.write(fill.words, field: Access.box)] + (fill.rest.isEmpty ? [] : try route(fill.rest, spoken: spoken))
    }
    if let typed = try dictated(text, spoken: spoken) { return typed }
    var intents: [Intent] = []
    while !consumesTail(text) {
      let range = NSRange(text.startIndex..., in: text)
      guard let separator = (spoken ? spokenChain : chain).firstMatch(in: text, range: range),
        let cut = Range(separator.range, in: text)
      else { break }
      let left = trimmed(String(text[..<cut.lowerBound]))
      let right = stripped(String(text[cut.upperBound...]))
      let item = try single(left)
      // Only split an explicit series of recognized commands. A question stays a question.
      switch item {
      case .question, .readWindow, .selected, .guide, .plan: break
      default:
        let next = right.split(separator: " ").first.map { $0.lowercased() } ?? ""
        if !verbs.contains(next), !controls.contains(next), !asks(right) {
          if text[cut].lowercased().contains("then") || !intents.isEmpty {
            throw RoutingError("Unrecognized step. No actions started.")
          }
          break
        }
        intents.append(item)
        guard intents.count < limit else { throw RoutingError("Use up to 12 steps.") }
        text = right
        continue
      }
      break
    }
    if !intents.isEmpty, let draft = draft(text) { return intents + [draft] }
    let last = try single(text)
    if !intents.isEmpty, case .question = last, !text.lowercased().hasPrefix("ask "), !asks(text) {
      throw RoutingError("Unrecognized last step. No actions started.")
    }
    return intents + [last]
  }

  /// “Open github.com, type my GitHub password and press Sign in”. These are never words to type.
  private static func password(_ text: String, spoken: Bool) throws -> [Intent]? {
    func steps(_ wish: SavedPassword.Wish) throws -> [Intent] {
      [.password(wish.name)] + (wish.rest.isEmpty ? [] : try route(wish.rest, spoken: spoken))
    }
    if let wish = SavedPassword.wish(text) { return try steps(wish) }
    // What comes before it may be words to type itself, and those keep the rest.
    guard text.lowercased().contains("password"), !consumesTail(text), Access.fill(text) == nil,
      Dictation.match(text.split(separator: " ").map(String.init), ended: true) == .none
    else { return nil }
    for joint in chain.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
      guard let cut = Range(joint.range, in: text), let wish = SavedPassword.wish(String(text[cut.upperBound...])) else { continue }
      let before = try route(String(text[..<cut.lowerBound]), spoken: spoken)
      return leads(before) ? before + (try steps(wish)) : nil
    }
    return nil
  }
  /// “write a prompt that says …” names its box. Plain “type …” keeps using the current one.
  private static func dictated(_ text: String, spoken: Bool) throws -> [Intent]? {
    let words = text.split(separator: " ").map(String.init)
    guard case .found(let start) = Dictation.match(words, ended: true), start.field != nil,
      start.start < words.count
    else { return nil }
    // Typed requests keep their own capitals and punctuation.
    var text = Array(words[start.start...])
    if let last = Dictation.signoff(text) { text = Dictation.trimmed(text, by: last.words) }
    let body = text.joined(separator: " ")
    let plain = body.trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
    guard !plain.isEmpty, plain.count <= 1200, ActionPolicy.clean(plain) else {
      throw RoutingError("Insert a single line of up to 1,200 characters.")
    }
    let steps = start.before.isEmpty ? [] : try route(place(start.before), spoken: spoken)
    guard leads(steps) else { throw RoutingError("I didn’t get the part before the text.") }
    return steps + (start.app.map { [.app($0)] } ?? []) + [.write(plain, field: start.field)]
  }
  /// Whether these steps can come right before typing. A question can't, so words that only
  /// look like one belong to the brain, which reads the whole request.
  static func leads(_ steps: [Intent]) -> Bool {
    !steps.contains {
      switch $0 {
      case .question, .readWindow, .selected, .guide, .plan, .pursue, .insight: return true
      // “Claude, start a new session” is an app and something else.
      case .app(let name): return name.contains(",") || name.split(separator: " ").count > 5
      default: return false
      }
    }
  }
  /// “open Claude and write a prompt about dogs”: Swoop writes it.
  private static func draft(_ text: String) -> Intent? {
    let words = Rules.normal(text).split(separator: " ").map(String.init)
    guard words.count > 3, ["write", "draft", "compose"].contains(words[0]),
      let thing = words.prefix(5).first(where: {
        ["prompt", "message", "note", "email", "reply", "comment", "post", "text"].contains($0)
      }), let next = words.drop(while: { $0 != thing }).dropFirst().first,
      ["about", "for", "to", "on", "that", "asking", "telling", "explaining", "with"].contains(next)
    else { return nil }
    return .draft(text, field: thing)
  }
  private static let bookmarks = [
    #"(?:open|go to|click|press|show) (?:on )?(?:the |my )?bookmark (?:called |named |for )?(.+)"#,
    #"(?:open|go to|click|press|show) (?:on )?(?:the |my )?(.+?) bookmark"#,
    #"(?:open|go to|click|press|show) (?:on )?(?:the |my )?(.+?) (?:from|in|on|inside) (?:the |my )?bookmarks?(?: bar| menu)?"#,
  ].map { try! NSRegularExpression(pattern: "(?i)^" + $0 + "[.]?$") }
  private static func bookmark(_ text: String) -> Intent? {
    guard text.count <= 100, chain.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) == nil
    else { return nil }
    for pattern in bookmarks {
      if let found = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
        let name = Range(found.range(at: 1), in: text)
      {
        return .bookmark(trimmed(String(text[name])))
      }
    }
    return nil
  }

  private static func single(_ text: String) throws -> Intent {
    if let bookmark = bookmark(text) { return bookmark }
    let phrase = Rules.normal(text)
    if let question = after(["ask "], text) { return .question(question) }
    // “open up” begins with “open”, so every one is tried.
    if let app = brings.lazy.compactMap({ after([$0], text) }).first(where: { Sites.assistant($0) != nil }) { return .app(app) }
    if let value = after(["type this "] + literals, text) {
      let literal: String
      if (value.hasPrefix("\"") && value.hasSuffix("\""))
        || (value.hasPrefix("“") && value.hasSuffix("”"))
      {
        literal = String(value.dropFirst().dropLast())
      } else {
        literal = value
      }
      guard !literal.isEmpty, literal.count <= 1200, ActionPolicy.clean(literal) else {
        throw RoutingError("Insert a single line of up to 1,200 characters.")
      }
      return .action(.insert(literal))
    }
    if let query = after(search, text) {
      var parts = URLComponents(string: "https://www.google.com/search")!
      parts.queryItems = [URLQueryItem(name: "q", value: query)]
      guard ActionPolicy.clean(query), let url = parts.url, ActionPolicy.safeWebsite(url) else {
        throw RoutingError("Shorten the search and remove control characters.")
      }
      return .action(.browse(url))
    }
    if let action = Rules.direct(text) { return .action(action) }
    if let menu = MenuOperation.parse(phrase) { return .action(.menu(menu)) }
    switch phrase {
    case "undo window move", "restore window", "restore this window", "restore the window",
      "put it back":
      return .action(.restore)
    case "center this window", "center window", "center the window", "center it":
      return .action(.tile("center"))
    case "summarize this window", "summarize the window", "summarize this page",
      "summarize this screen",
      "read this window", "explain this window", "what is on my screen", "what s on my screen",
      "what am i looking at", "what s on this page", "describe this window",
      "look at my screen", "look at the screen", "look at this", "screenshot my screen",
      "take a screenshot", "take a screenshot of my screen":
      return .readWindow(text)
    case "summarize selection", "summarize the selection", "summarize selected text",
      "summarize this selection",
      "explain selection", "explain the selection", "explain selected text",
      "explain this selection",
      "read selection", "read the selection", "read selected text":
      return .selected(text, replace: false)
    case "rewrite selection", "rewrite the selection", "rewrite selected text",
      "fix grammar in selection",
      "fix the selected text", "fix selected text", "shorten selection", "shorten the selection":
      return .selected(text, replace: true)
    default: break
    }
    if let task = after(
      ["rewrite the selection ", "rewrite selection ", "rewrite selected text "], text)
    {
      return .selected("Rewrite this text " + task, replace: true)
    }
    if let name = after(["show me ", "where is ", "where s ", "highlight ", "locate "], text) {
      // “Show me how to add a mask” is a lesson, not a thing on screen.
      if ["how ", "what ", "where ", "which ", "when ", "why "].contains(where: name.lowercased().hasPrefix) {
        throw RoutingError("I need Claude to show you that.")
      }
      return .guide(name)
    }
    if let name = after(["focus on ", "focus ", "select field ", "click into "], text) {
      return .focus(name)
    }
    if let name = after(["press ", "hit "], text), let key = Key(spoken: name) { return .key(key) }
    if let name = after(
      ["click on ", "click ", "press ", "tap ", "switch to the tab ", "switch to tab "], text)
    {
      return .press(name)
    }
    if let destination = after(visits + openers, text) {
      if destination.contains("/") || destination.contains(":")
        || destination.contains(".") && !destination.hasSuffix(".")
      {
        let low = destination.lowercased()
        guard !destination.contains(where: \.isWhitespace), !destination.contains("\\"),
          !destination.contains("@") || Access.allows(.freely), !destination.contains("%00"), !destination.hasPrefix("/"),
          !destination.contains("://") || low.hasPrefix("https://") || low.hasPrefix("http://"),
          let url = ActionPolicy.address(destination), ActionPolicy.safeWebsite(url)
        else { throw RoutingError("Use a public HTTPS website without credentials or a port.") }
        return .action(.browse(url))
      }
      if after(visits, text) != nil {
        if let site = Sites.find(destination), site.browser == nil {
          return .action(.browse(site.url))
        }
        // “go to Messages” is an app. “go to the next page” is something in the window.
        let words = Rules.normal(destination).split(separator: " ").map(String.init)
        if words.count <= 3, !words.isEmpty,
          !["page", "tab", "button", "section", "top", "bottom", "end"].contains(words.last!)
        {
          return .app(destination)
        }
        return .press(text)
      }
      return .app(destination)
    }
    if ["next page", "previous page", "go to next page", "go to previous page"].contains(phrase) {
      return .press(phrase)
    }
    if let verb = phrase.split(separator: " ").first, controls.contains(String(verb)),
      !text.hasSuffix("?"), text.count <= 120
    {
      return .within(text)
    }
    // “Outlook in my Google Chrome”: naming the place is enough.
    if phrase.split(separator: " ").count <= 8, Sites.find(text)?.browser != nil { return .app(text) }
    return .question(text)
  }
}
