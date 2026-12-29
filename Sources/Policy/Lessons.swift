import Foundation

/// Something the user said about how Swoop should behave, rather than a task.
public enum Feedback: Equatable, Sendable {
  /// “When I say inbox, open my Gmail inbox.”
  case shortcut(String, String)
  /// “No, I meant open Gmail.” Replaces the last request and runs now.
  case correction(String)
  /// Anything else worth remembering. `last` means it is about the last request.
  case note(String, last: Bool)
  case recall, forget
  /// “Learn that.” Keep the rewording that worked after a miss.
  case keep

  private static func match(_ pattern: String, _ text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: "(?i)^" + pattern + "$"),
      let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { return nil }
    return (0..<found.numberOfRanges).map {
      Range(found.range(at: $0), in: text).map { trimmed(String(text[$0])) } ?? ""
    }
  }
  public static func trimmed(_ raw: String) -> String {
    raw.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\"“”'‘’.,!:"))
  }
  private static let wrong =
    #"(?:no+|nope|wrong|not that|not that one|that(?:['’]?s| is| was) (?:wrong|not (?:right|it|what i (?:meant|wanted|said|asked(?: for)?)))|that (?:isn|wasn)['’]?t (?:right|it|what i (?:meant|wanted|said|asked(?: for)?)))"#
  private static let gap = #"[,.!]?\s+"#

  /// “No”, “wrong”, “that didn't work”: the last thing done was not what they wanted.
  public static func unhappy(_ raw: String) -> Bool {
    let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
    return match("(?:" + wrong + #")(?:[,.!]?\s+.*|[.!]+)?"#, text) != nil
      || match(#"that (?:didn't|did not) work.*"#, text) != nil
  }
  /// “Nice job”, “that worked”: there is nothing to change.
  public static func praises(_ raw: String) -> Bool {
    match(#"(?:that (?:worked|was (?:right|good|great|perfect))|(?:good|great|nice) job).*"#, trimmed(raw)) != nil
  }
  /// “Next time …”, “you should …”, “don't … again”: about how to work from now on, not only now.
  public static func lasting(_ raw: String) -> Bool {
    let text = raw.replacingOccurrences(of: "’", with: "'")
    return match(#".*\b(?:next time|from now on|you should|you shouldn't|always|never|anymore|again)\b.*"#, text) != nil
  }
  public static func parse(_ raw: String) -> Feedback? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .replacingOccurrences(of: "’", with: "'")
    if let body = match(#"(?:hey )?swoop[,]?\s+(.+)"#, text) { text = body[1] }
    guard text.count <= 600, !text.hasSuffix("?") || Rules.normal(text).hasPrefix("what ") else {
      return nil
    }
    switch Rules.normal(text) {
    case "what have you learned", "what did you learn", "what do you remember",
      "show me what you learned", "show what you learned", "what have you learned from me":
      return .recall
    case "forget that", "forget the last one", "forget what i just said", "forget the last lesson",
      "unlearn that", "undo that lesson", "don t remember that":
      return .forget
    case "learn that", "yes learn that", "yes learn it", "learn it", "remember that",
      "yes remember that":
      return .keep
    default: break
    }
    guard !text.hasSuffix("?") else { return nil }

    let opening = #"(?:(?:remember|next time|from now on)(?: that)?[,]?\s+)?"#
    let spoken = #"(?:when|whenever|if) i (?:say|ask for|ask you to|tell you to|ask you|ask|type)\s+"#
    let verbs = "open|go to|show|launch|search|google|press|click|visit|switch to|scroll|play"
    for pattern in [
      opening + spoken
        + #"(.+?)[,]?\s+(?:i mean|i want you to|i want|you should|that means|it means|just|please)\s+(.+)"#,
      opening + spoken + #"(.+?),\s*(?:then )?(.+)"#,
      opening + spoken + #"(.+?)\s+(?:then )?((?:"# + verbs + #")\s.+)"#,
      opening + #"by (.+?)[,]? i mean\s+(.+)"#,
    ] {
      if let found = match(pattern, text), !found[1].isEmpty, !found[2].isEmpty {
        return .shortcut(found[1], found[2])
      }
    }
    if let found = match("(?:" + wrong + gap + #")*i (?:meant|mean)(?: to say)?[,:]?\s+(.+)"#, text)
      ?? match("(?:" + wrong + gap + #")+i (?:said|wanted)(?: you to| to)?[,:]?\s+(.+)"#, text)
      ?? match(
        "(?:" + wrong + gap + ")+((?:" + verbs + #")\s.+)"#, text)
    {
      return .correction(found[1])
    }
    if Rules.isStop(text) || Rules.normal(text).hasPrefix("never mind") { return nil }
    for pattern in [
      "(?:" + wrong + #")(?:[,.!]?\s+.*)?"#, #"next time[,]?\s.+"#, #"you should(?:'ve| have| of)?\s.+"#,
      #"(?:don't|do not|stop) .+ (?:again|anymore|next time)"#, #"that (?:didn't|did not) work.*"#,
      #"that (?:worked|was (?:right|good|great|perfect)).*"#, #"(?:good|great|nice) job.*"#,
    ] where match(pattern, text) != nil {
      return .note(text, last: true)
    }
    for pattern in [
      #"(?:remember|learn|note|keep in mind)(?: that| to|[,:])\s+(.+)"#,
      #"remember ((?:i|my|when|how|not to)\s.+)"#, #"(?:here's (?:some )?)?feedback[,:]?\s+(.+)"#,
      #"((?:from now on|in the future)[,]?\s.+)"#, #"((?:always|never)\s.+)"#,
    ] {
      if let found = match(pattern, text) { return .note(found[1], last: false) }
    }
    return nil
  }
}

/// What Swoop has learned, kept as plain Markdown so it can be read and edited anywhere.
public struct Lessons: Equatable, Sendable {
  public struct Shortcut: Equatable, Sendable {
    public let said, command: String
    public init(said: String, command: String) {
      self.said = said
      self.command = command
    }
  }
  public private(set) var shortcuts = [Shortcut]()
  /// Steps that worked once and run on their own now.
  public private(set) var practiced = [Shortcut]()
  public private(set) var notes = [String]()
  /// Questions Swoop found the answer to, and the page that had it.
  public private(set) var routes = [Route]()
  /// Requests that haven't worked yet.
  public private(set) var misses = [String]()
  public struct Route: Equatable, Sendable {
    public let question: String
    public let url: URL
    public init(question: String, url: URL) {
      self.question = question
      self.url = url
    }
  }
  public static let shortcutsTitle = "## Shortcuts"
  public static let practicedTitle = "## Learned by doing"
  public static let notesTitle = "## Lessons"
  public static let routesTitle = "## Where to look"
  public static let missesTitle = "## Still working on"
  public static let template = """
    # Swoop Learned

    Swoop adds a line here when you teach or correct it, and rereads this note before each request. Edit or delete any line. It saves words only, never screenshots or recordings.

    ## Shortcuts

    ## Lessons

    ## Where to look

    ## Still working on

    """
  public init() {}

  private static let stamp = #" · \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$"#
  private static func body(_ line: String) -> String {
    line.replacingOccurrences(of: stamp, with: "", options: .regularExpression)
  }
  private static func time(_ line: String) -> String? {
    line.range(of: stamp, options: .regularExpression).map { String(line[$0]) }
  }
  private static func shortcut(_ line: String) -> Shortcut? {
    let regex = try! NSRegularExpression(pattern: #"^\s*[-*] ["“](.+?)["”]\s*(?:→|->)\s*(.+)$"#)
    let text = body(line)
    guard let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let said = Range(found.range(at: 1), in: text), let command = Range(found.range(at: 2), in: text)
    else { return nil }
    return Shortcut(said: String(text[said]), command: Feedback.trimmed(String(text[command])))
  }

  public init(markdown: String) {
    var section = ""
    for line in markdown.components(separatedBy: .newlines) {
      if line.hasPrefix("#") { section = line.trimmingCharacters(in: .whitespaces) }
      if section == Self.shortcutsTitle, let item = Self.shortcut(line),
        Self.allowed(item.said, item.command) == nil
      {
        shortcuts.append(item)
      } else if section == Self.practicedTitle, let item = Self.shortcut(line),
        Self.allowed(item.said, item.command) == nil
      {
        practiced.append(item)
      } else if section == Self.notesTitle, line.hasPrefix("- ") || line.hasPrefix("* ") {
        let text = Self.body(line).dropFirst(2).trimmingCharacters(in: .whitespaces)
        if !text.isEmpty, text.count <= 400, Self.savable(text) { notes.append(text) }
      } else if section == Self.routesTitle, let item = Self.shortcut(line), Self.asks(item.said),
        let url = URL(string: item.command), ActionPolicy.safeWebsite(url)
      {
        routes.append(Route(question: item.said, url: url))
      } else if section == Self.missesTitle, let said = Self.quoted(line) {
        misses.append(said)
      }
    }
  }

  static func quoted(_ line: String) -> String? {
    guard line.hasPrefix("- “") || line.hasPrefix("* “"), let end = line.firstIndex(of: "”")
    else { return nil }
    return String(line[line.index(line.startIndex, offsetBy: 3)..<end])
  }
  private static let common: Set<String> = [
    "how", "much", "many", "do", "does", "did", "i", "my", "me", "the", "a", "an", "is", "are",
    "what", "s", "whats", "have", "has", "had", "in", "on", "of", "for", "to", "you", "can",
    "tell", "show", "right", "now", "still", "currently", "about", "there", "it", "that", "this",
    "please", "check", "with", "and", "at", "be", "got", "get",
  ]
  private static func key(_ text: String) -> Set<String> {
    Set(Rules.normal(text).split(separator: " ").map(String.init)).subtracting(common)
  }
  /// Whether this is a question with an answer somewhere, and not a request or a remark. Only then
  /// is the page worth remembering.
  public static func asks(_ raw: String) -> Bool {
    let all = Rules.normal(raw).split(separator: " ").map(String.init)
    var words = all.drop { ["hey", "ok", "okay", "so", "and", "um", "please", "swoop"].contains($0) }
    if let first = words.first, ["can", "could", "would"].contains(first), words.dropFirst().first == "you" {
      words = words.dropFirst(2).drop { $0 == "please" }
    }
    let times: Set<String> = ["week", "month", "year", "morning", "afternoon", "evening", "semester", "weekend", "term"]
    guard let first = words.first, words.count > 1, Set(words).isDisjoint(with: ["screen", "these", "here"]),
      // “This week” is a time. “This email” is something in front of them.
      !words.indices.contains(where: { words[$0] == "this" && !($0 + 1 < words.endIndex && times.contains(words[$0 + 1])) })
    else { return false }
    return [
      "what", "whats", "where", "when", "who", "which", "how", "is", "are", "do", "does", "did", "am", "was", "were", "has",
      "have", "will", "check", "find", "look",
    ].contains(first) || (first == "tell" || first == "show") && words.dropFirst().first == "me"
  }
  /// The page that answered a question like this one before.
  public func route(for question: String) -> URL? {
    let asked = Self.key(question)
    guard !asked.isEmpty else { return nil }
    let best = routes.map { route -> (Double, URL) in
      let known = Self.key(route.question)
      let shared = Double(asked.intersection(known).count)
      return (shared / Double(max(1, asked.union(known).count)), route.url)
    }.max { $0.0 < $1.0 }
    return best.flatMap { $0.0 >= 0.6 ? $0.1 : nil }
  }
  public func missed(_ text: String) -> Bool {
    misses.contains { Rules.normal($0) == Rules.normal(text) }
  }
  /// Keep a page, without anything that could identify a search or a session.
  public static func page(_ url: URL) -> URL? {
    guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    parts.query = nil
    if let part = parts.fragment, part.count > 24 || !savable(part) { parts.fragment = nil }
    guard let clean = parts.url, ActionPolicy.safeWebsite(clean), clean.absoluteString.count <= 160,
      savable(clean.absoluteString), clean.host != "www.google.com" || clean.path != "/search"
    else { return nil }
    return clean
  }

  /// The note may sync to other devices, so secrets and long numbers stay out of it.
  public static func savable(_ text: String) -> Bool {
    let digits = text.replacingOccurrences(of: #"[\s-]"#, with: "", options: .regularExpression)
    return ActionPolicy.clean(text) && !ActionPolicy.sensitive(text)
      && digits.range(of: #"\d{9}"#, options: .regularExpression) == nil
  }
  /// Steps a shortcut may stand for. Typing and rewriting always need the user's own words.
  public static func runnable(_ command: String) -> Bool {
    guard command.count <= 200, let steps = try? Router.route(command) else { return false }
    return steps.allSatisfy {
      switch $0 {
      case .app, .press, .within, .focus, .guide, .readWindow, .backstage: return true
      case .action(let action):
        if case .insert = action { return false }
        return true
      case .bookmark, .find: return true
      case .insight: return true
      case .key(let key): return key.care(inField: false, searching: false) == .free
      case .selected, .question, .plan, .write, .password, .draft, .pursue, .later: return false
      }
    }
  }
  private static func asks(_ step: Intent) -> Bool {
    switch step {
    case .question, .find: true
    default: false
    }
  }
  /// A question paired with a site: go there and read the answer.
  public static func route(_ said: String, _ command: String) -> Route? {
    guard savable(said), said.split(separator: " ").count > 2,
      let steps = try? Router.route(said), steps.count == 1, asks(steps[0]),
      let place = try? Router.route(command), place.count == 1,
      case .action(.browse(let url)) = place[0], let page = page(url)
    else { return nil }
    return Route(question: said, url: page)
  }
  /// Why a shortcut can't be saved, or nil when it can.
  public static func allowed(_ said: String, _ command: String) -> String? {
    let phrase = Rules.normal(said)
    if !savable(said) || !savable(command) {
      return "I don’t save passwords, codes or long numbers."
    }
    if phrase.count < 2 || said.count > 200 || Rules.isStop(said) || Feedback.parse(said) != nil {
      return "Pick a different phrase for that shortcut."
    }
    if phrase == Rules.normal(command) { return "That’s already what it does." }
    return runnable(command) ? nil : "I don’t know how to do “" + command + "” yet."
  }

  /// Whether a spoken correction should become a lasting shortcut. A misheard correction must
  /// never change what a real command does, or point somewhere that doesn't exist.
  /// `known` tells whether a name is an app, site or project.
  public static func teaches(_ said: String, _ command: String, known: (String) -> Bool) -> Bool {
    guard allowed(said, command) == nil, let new = try? Router.route(command, spoken: true) else {
      return false
    }
    func name(_ step: Intent) -> String? {
      if case .app(let name) = step { return name }
      return nil
    }
    guard new.allSatisfy({ name($0).map(known) ?? true }) else { return false }
    // What was said already works: it was a slip of the tongue or of the microphone.
    if let old = try? Router.route(said, spoken: true),
      old.allSatisfy({ step in
        switch step {
        case .app(let name): return known(name)
        case .action, .insight: return true
        default: return false
        }
      })
    {
      return false
    }
    return true
  }

  /// Replace whole steps the user has given a shortcut. One pass, so shortcuts can't loop.
  public func expand(_ text: String) -> String {
    func command(_ step: String) -> String? {
      let phrase = Rules.normal(step)
      return shortcuts.last { Rules.normal($0.said) == phrase }?.command
    }
    if let whole = command(text) { return whole }
    var result = ""
    var rest = Substring(text)
    // Dictated or searched text keeps the user's exact words.
    while !Router.consumesTail(String(rest)) {
      let range = NSRange(rest.startIndex..<rest.endIndex, in: text)
      guard let found = Router.chain.firstMatch(in: text, range: range),
        let cut = Range(found.range, in: text)
      else {
        return result + (command(String(rest)) ?? String(rest))
      }
      let step = String(text[rest.startIndex..<cut.lowerBound])
      result += (command(step) ?? step) + text[cut]
      rest = text[cut.upperBound...]
    }
    return result + rest
  }

  /// The most recent lessons, short enough to go with every local model request.
  public var context: [String]? {
    var size = 0
    let recent = notes.suffix(20).reversed().prefix {
      size += $0.count
      return size <= 1500
    }
    return recent.isEmpty ? nil : recent.reversed()
  }
  public var summary: String {
    let lines =
      shortcuts.suffix(12).map { "“" + $0.said + "” → " + $0.command } + notes.suffix(12)
      + practiced.suffix(8).map { "“" + $0.said + "” → " + $0.command }
      + routes.suffix(6).map { "“" + $0.question + "” → " + ($0.url.host ?? "") }
    return lines.isEmpty
      ? "Nothing yet. Correct me with “no, I meant…”, or say “when I say…” or “remember that…”."
      : lines.joined(separator: "\n")
  }

  // MARK: Editing the note. Every other line stays exactly as it was.

  public static func add(shortcut: Shortcut?, note: String?, to markdown: String, at date: Date)
    -> String
  {
    let stamp = stamp(date)
    var lines = markdown.components(separatedBy: "\n")
    if let shortcut {
      // The newest meaning of a phrase replaces the old one.
      let phrase = Rules.normal(shortcut.said)
      if let (start, end) = range(shortcutsTitle, in: lines) {
        for n in (start..<end).reversed()
        where Self.shortcut(lines[n]).map({ Rules.normal($0.said) == phrase }) == true {
          lines.remove(at: n)
        }
      }
      insert("- “" + shortcut.said + "” → " + shortcut.command + stamp, shortcutsTitle, &lines)
    }
    if let note { insert("- " + note + stamp, notesTitle, &lines) }
    return lines.joined(separator: "\n")
  }
  public static func add(route: Route, to markdown: String, at date: Date) -> String {
    var lines = markdown.components(separatedBy: "\n")
    remove(route.question, from: routesTitle, in: &lines)
    remove(route.question, from: missesTitle, in: &lines)
    insert(
      "- “" + route.question + "” → " + route.url.absoluteString + stamp(date), routesTitle, &lines)
    return lines.joined(separator: "\n")
  }
  /// Note a request that failed and why. Asking again replaces the older line.
  public static func add(miss: String, reason: String, to markdown: String, at date: Date) -> String
  {
    var lines = markdown.components(separatedBy: "\n")
    remove(miss, from: missesTitle, in: &lines)
    if let (start, end) = range(missesTitle, in: lines) {
      let old = (start..<end).filter { quoted(lines[$0]) != nil }
      for n in old.prefix(max(0, old.count - 29)).reversed() { lines.remove(at: n) }
    }
    insert("- “" + miss + "” · " + reason + stamp(date), missesTitle, &lines)
    return lines.joined(separator: "\n")
  }
  /// It works now, so it comes off the list.
  public static func solve(_ text: String, in markdown: String) -> String {
    var lines = markdown.components(separatedBy: "\n")
    remove(text, from: missesTitle, in: &lines)
    return lines.joined(separator: "\n")
  }
  private static func remove(_ said: String, from title: String, in lines: inout [String]) {
    guard let (start, end) = range(title, in: lines) else { return }
    let phrase = Rules.normal(said)
    for n in (start..<end).reversed()
    where quoted(lines[n]).map({ Rules.normal($0) == phrase }) == true { lines.remove(at: n) }
  }
  static func stamp(_ date: Date) -> String {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "yyyy-MM-dd HH:mm:ss"
    return " · " + format.string(from: date)
  }

  /// Remove what was saved last. Lines the user wrote have no time and are never chosen.
  public static func forget(in markdown: String) -> (text: String, removed: [String]) {
    var lines = markdown.components(separatedBy: "\n")
    let spans = [shortcutsTitle, practicedTitle, notesTitle, routesTitle].compactMap { range($0, in: lines) }
    let candidates = spans.flatMap { Array($0.0..<$0.1) }
    guard let newest = candidates.compactMap({ time(lines[$0]) }).max() else {
      return (markdown, [])
    }
    let gone = candidates.filter { time(lines[$0]) == newest }.sorted()
    let removed = gone.map { String(body(lines[$0]).dropFirst(2)) }
    for n in gone.reversed() { lines.remove(at: n) }
    return (lines.joined(separator: "\n"), removed)
  }
  static func range(_ title: String, in lines: [String]) -> (Int, Int)? {
    guard
      let start = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == title })
    else { return nil }
    let end = lines[(start + 1)...].firstIndex { $0.hasPrefix("#") } ?? lines.count
    return (start + 1, end)
  }
  static func insert(_ line: String, _ title: String, _ lines: inout [String]) {
    guard let (start, end) = range(title, in: lines) else {
      if lines.last?.isEmpty == false { lines.append("") }
      lines += [title, "", line, ""]
      return
    }
    if let last = lines[start..<end].lastIndex(where: {
      !$0.trimmingCharacters(in: .whitespaces).isEmpty
    }) {
      lines.insert(line, at: last + 1)
    } else {
      lines.replaceSubrange(start..<end, with: ["", line, ""])
    }
  }
}
