import Foundation

/// A request Swoop was in the middle of when it closed, so it can go on with it.
public struct Unfinished: Codable, Equatable, Sendable {
  /// Everything the person said for it.
  public var words: String
  /// The steps that are done.
  public var done: [String]
  /// What it was in the middle of, if that was a step nobody can take back.
  public var risky: String?
  public var isChat = false
  /// One of the steps that are done can't be taken back.
  public var isWeighty = false
  /// How many messages it sent. The person's “send it” was for those, so there is none left for another one.
  public var sent = 0
  /// How often it already went on by itself. If that ends Swoop again, it asks first.
  public var tries = 0
  /// It stood still until the person's word when Swoop closed, so it still does after that.
  public var isHeld: Bool?
  /// The Mac went to sleep in the middle of it. Swoop itself stayed open.
  public var slept: Bool?
  /// Its words were said long before, for a timer or a watched window.
  public var isEarly: Bool?
  /// Requests that come after it.
  public var next: [String]
  /// One from before that was still open when this one began. It stays open.
  public var open: [Unfinished]?
  public var began, saved: Date
  public init(_ words: String, done: [String] = [], next: [String] = [], began: Date, saved: Date) {
    (self.words, self.done, self.next, self.began, self.saved) = (words, done, next, began, saved)
  }
  public enum Fate: Equatable, Sendable { case goOn, ask, forget }
  /// For this long it goes on by itself. After that the person may have moved on, so it asks.
  public static let fresh = 30 * 60.0
  public func fate(at now: Date) -> Fate {
    let age = now.timeIntervalSince(saved)
    guard !words.isEmpty || !next.isEmpty, age < 3 * 86400, age > -60 else { return .forget }
    return age < Self.fresh && !isChat && risky == nil && isHeld != true ? .goOn : .ask
  }
  /// The steps that are left of a request that only opens apps. Nil when somebody has to look at the screen first.
  public var rest: [Intent]? {
    guard !isChat, risky == nil, !isWeighty, let steps = try? Router.route(words), steps.count > done.count else { return nil }
    /// The title a step has once it is done, or a part of it.
    func name(_ step: Intent) -> String? {
      switch step {
      case .app(let name): return name
      case .action(.open(let bundle)): return Rules.apps[bundle]
      default: return nil
      }
    }
    let names = steps.compactMap(name)
    guard names.count == steps.count, zip(names, done).allSatisfy({ Rules.normal($1).contains(Rules.normal($0)) }) else { return nil }
    return Array(steps.dropFirst(done.count))
  }
  /// “Put my Mac to sleep” or “restart Swoop” is over once that happened. Going on with it would do it again.
  public static func endsItself(_ words: String) -> Bool {
    let mac = "(?:my |the |this )?(?:mac(?:book)?(?: pro| air| mini| studio)?|imac|computer|laptop|screen|display|swoop)"
    let all = [
      "(?:put|send) \(mac) to sleep", "(?:restart|reboot|relaunch|reopen|quit|close|update|shut ?down|(?:turn|switch|power) off|lock|sleep) \(mac)",
      "(?:turn|switch) \(mac) off", "shut \(mac) down", "log (?:me )?out(?: of \(mac))?", "go to sleep|sleep|lock|restart|reboot|shut ?down",
    ]
    // Only where an order begins, and with nothing but a when or why after it. “Update the Swoop readme” and “email Sam
    // that I will restart my Mac” are something else.
    let lead = "(?:(?:now|just|also|please|hey|ok|okay|swoop|after that|finally|can you|could you|will you|would you|go ahead and|let s|make sure to|you should|i (?:want|need|d like)(?: you)? to) )*"
    let tail = "(?: (?:now|please|again|for me|right (?:now|away)|when|once|after|as soon as|before|until|if|because|so|to|in|at|for|tonight|tomorrow|completely)\\b.*)?"
    let parts = words.replacing(#/(?i)\b(?:and|then)\b|[,;.!?\n]/#, with: "\n").split(separator: "\n")
    return parts.contains { Rules.normal(String($0)).range(of: "^" + lead + "(?:" + all.joined(separator: "|") + ")" + tail + "$", options: .regularExpression) != nil }
  }
  /// Words with a password or a code in them never go to the disk.
  public static func mayKeep(_ words: String) -> Bool { !ActionPolicy.secret(words) && !Rules.normal(words).contains("password is") }
  /// What every such story ends with.
  static let ask = "Say “go on” or “forget it”."
  public var story: String {
    let what = "“" + words.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(120) + "”"
    let cause = slept == true ? "Your Mac went to sleep" : "Swoop closed"
    if let risky { return cause + " in the middle of " + what + ", while it did this: " + risky + ". Check whether that happened. " + Self.ask }
    if isChat { return cause + " during the chat for " + what + ". " + Self.ask }
    return cause + " in the middle of " + what + ". " + Self.ask
  }
  /// Such a question at the end of a paragraph.
  static func story(in text: String) -> String? {
    guard text.hasSuffix(ask) else { return nil }
    return ["Your Mac went to sleep ", "Swoop closed "].compactMap { text.range(of: $0)?.lowerBound }.min().map { String(text[$0...]) }
  }
  /// What the brain hears before it goes on.
  public static let note = "This was interrupted in the middle, because Swoop was closed or the Mac went to sleep. Look at the screen first. The steps above are done: don’t send, delete, buy or post anything again"
}
