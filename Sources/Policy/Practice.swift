import Foundation

/// What Swoop picks up by doing. A request that Claude worked out once, in a few plain steps,
/// runs straight away the next time.
extension Lessons {
  /// Something that was done for a request and could be done again.
  public enum Did: Equatable, Sendable {
    case open(String), go(URL), press(String), key(Key), bookmark(String), other
  }
  private static let fillers: Set<String> = [
    "my", "the", "a", "an", "please", "swoop", "hey", "ok", "okay", "just", "up", "me", "for",
  ]
  private static let openers = [
    "can you", "could you", "would you", "i want to", "i need to", "take me to", "bring me to", "get me to",
    "go to", "go into", "pull", "bring", "switch to", "navigate to", "open", "launch", "show",
    "visit",
  ]
  private static let endings = [
    "in google chrome", "on google chrome", "in chrome", "on chrome", "in browser", "right now", "real quick",
    "again",
  ]
  /// The part of a request that names what is wanted: “open up my calendar in Chrome” and
  /// “go to the calendar” are the same.
  public static func core(_ said: String) -> String {
    var text = Rules.normal(said).split(separator: " ").map(String.init).filter { !fillers.contains($0) }
      .joined(separator: " ")
    var before = ""
    while before != text {
      before = text
      for word in openers where text.hasPrefix(word + " ") { text = String(text.dropFirst(word.count + 1)) }
      // “Start a new chat” and “open a new chat” are one request.
      for word in ["start new ", "create new ", "make new ", "begin new "] where text.hasPrefix(word) {
        text = String(text.dropFirst(word.count - 4))
      }
      for word in endings where text.hasSuffix(" " + word) { text = String(text.dropLast(word.count + 1)) }
    }
    return text
  }
  /// Words that mean something else each time, so the same steps would be wrong later.
  private static let changing: Set<String> = [
    "this", "that", "these", "those", "it", "its", "here", "there", "last", "latest", "newest", "recent",
    "first", "second", "third", "next", "previous", "unread", "today", "tonight", "tomorrow", "yesterday",
    "again", "another", "other", "same", "current", "top", "bottom", "more", "him", "her", "them", "back",
    "undo", "instead", "also", "else", "random", "someone", "something", "send", "delete", "pay", "buy",
    "write", "type", "say", "saying", "reply", "search", "chat with", "ask", "tell",
  ]

  /// Buttons that do something to whatever is open, which may be something else next time.
  private static let acting: Set<String> = [
    "archive", "unarchive", "mute", "unmute", "follow", "unfollow", "like", "unlike", "star", "unstar",
    "pin", "unpin", "mark", "block", "unblock", "report", "snooze", "spam", "hide", "move", "rename",
    "duplicate", "copy", "cut", "paste", "save", "done", "close", "reply", "edit", "add", "join", "leave",
    "end", "stop", "clear", "apply", "ok", "yes", "no", "cancel", "undo", "redo", "enable", "disable",
    "turn", "connect", "disconnect", "complete", "resolve", "assign", "label", "react", "retry", "skip",
  ]

  /// The shortcut this success teaches, or nil when the steps wouldn't be right another time.
  /// `front` and `page` are what was in front at the start. `known` tells names Swoop already opens.
  public static func practice(
    _ said: String, _ did: [Did], front: String?, page: URL? = nil, known: (String) -> Bool
  ) -> Shortcut? {
    let words = Rules.normal(said).split(separator: " ").map(String.init)
    let core = core(said)
    guard (1...12).contains(words.count), core.count >= 3, !said.hasSuffix("?"),
      changing.isDisjoint(with: words), !words.contains(where: { $0.contains(where: \.isNumber) }),
      // What already works on its own stays as it is.
      !known(core), !Rules.isStop(said)
    else { return nil }
    var steps = [Did]()
    for step in did where steps.last != step { steps.append(step) }
    switch steps.first {
    case .press, .key:
      // A button means nothing without its app or site, so the user has to have named it.
      if let front, (" " + core + " ").contains(" " + Rules.normal(front) + " ") {
        steps.insert(.open(front), at: 0)
      } else if let host = page?.host,
        let site = core.split(separator: " ").compactMap({ Sites.find(String($0))?.url }).first(where: { $0.host == host })
      {
        steps.insert(.go(site), at: 0)
      } else {
        return nil
      }
    default: break
    }
    guard (1...4).contains(steps.count) else { return nil }
    var parts = [String]()
    for step in steps {
      switch step {
      case .open(let name):
        guard known(name) else { return nil }
        parts.append("open " + name)
      case .go(let url):
        // Pages with an account, a search or a session in the address are not kept.
        guard Self.page(url) == url, !url.pathComponents.contains(where: { $0.count > 40 }),
          url.path.range(of: #"\d{5}"#, options: .regularExpression) == nil
        else { return nil }
        parts.append("go to " + url.absoluteString)
      case .press(let label):
        let name = Rules.normal(label).split(separator: " ")
        guard (1...4).contains(name.count), label.count <= 32, !label.contains(where: \.isNumber),
          [.open, .named].contains(ActionPolicy.care(label: label)),
          !acting.contains(String(name[0]))
        else { return nil }
        parts.append("click " + label)
      case .key(let key):
        guard key.care(inField: false, searching: false) == .free else { return nil }
        parts.append("press " + key.title)
      case .bookmark(let title):
        guard title.count <= 40 else { return nil }
        parts.append("open the " + title + " bookmark")
      case .other: return nil
      }
    }
    let command = parts.joined(separator: " then ")
    guard allowed(said, command) == nil, let route = try? Router.route(command), route.count == steps.count,
      zip(route, steps).allSatisfy(same)
    else { return nil }
    return Shortcut(said: said, command: command)
  }
  /// The written command has to mean exactly what was done.
  private static func same(_ intent: Intent, _ step: Did) -> Bool {
    switch (intent, step) {
    case (.app(let a), .open(let b)): return a == b
    case (.action(.open), .open): return true
    case (.action(.browse(let a)), .go(let b)): return a == b
    case (.press(let a), .press(let b)): return a == b
    case (.key(let a), .key(let b)): return a == b
    case (.bookmark(let a), .bookmark(let b)): return Rules.normal(a) == Rules.normal(b)
    default: return false
    }
  }

  /// A request that asks for the same thing as something taught or learned, in other words.
  /// What the user taught comes first.
  public func similar(_ text: String) -> (shortcut: Shortcut, practiced: Bool)? {
    let asked = Self.core(text)
    guard !asked.isEmpty, text.count <= 200 else { return nil }
    if let taught = shortcuts.last(where: { Self.core($0.said) == asked }) { return (taught, false) }
    return practiced.last { Self.core($0.said) == asked }.map { ($0, true) }
  }
  public static func add(practiced: Shortcut, to markdown: String, at date: Date) -> String {
    var lines = drop(practiced.said, from: markdown).components(separatedBy: "\n")
    if let (start, end) = range(practicedTitle, in: lines) {
      // Old ones make room. Anything used again is learned again.
      let old = (start..<end).filter { quoted(lines[$0]) != nil }
      for n in old.prefix(max(0, old.count - 119)).reversed() { lines.remove(at: n) }
    }
    insert("- “" + practiced.said + "” → " + practiced.command + stamp(date), practicedTitle, &lines)
    return lines.joined(separator: "\n")
  }
  /// It didn't work this time, or the user said it was wrong.
  public static func drop(_ said: String, from markdown: String) -> String {
    var lines = markdown.components(separatedBy: "\n")
    guard let (start, end) = range(practicedTitle, in: lines) else { return markdown }
    let phrase = core(said)
    for n in (start..<end).reversed() where quoted(lines[n]).map({ core($0) == phrase }) == true {
      lines.remove(at: n)
    }
    return lines.joined(separator: "\n")
  }
}

/// Commands that are plainly finished, so nobody has to wait out a long pause.
public enum Finished {
  /// `names` are the apps on this Mac, in plain lowercase.
  public static func command(_ text: String, names: Set<String>) -> Bool {
    let words = text.split(separator: " ")
    guard (2...7).contains(words.count), let steps = try? Router.route(text, spoken: true), steps.count == 1
    else { return false }
    func ends(_ name: String) -> Bool {
      // “Google” may still become “Google Chrome”.
      !names.contains { $0.hasPrefix(name + " ") }
    }
    switch steps[0] {
    case .app(let raw):
      let name = Sites.name(raw)
      return (names.contains(name) || names.contains("google " + name) || Sites.find(raw) != nil) && ends(name)
    case .action(.open): return ends(Sites.name(words.dropFirst().joined(separator: " ")))
    case .action(.browse):
      return (1...2).contains { Sites.find(words.dropFirst($0).joined(separator: " ")) != nil }
    case .action(let action): return Rules.simpleActions.contains(action)
    default: return false
    }
  }
}
