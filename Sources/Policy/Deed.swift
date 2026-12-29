import Foundation

/// How the user says yes to a step that is waiting: “send it”, “delete it” or “do it”.
public enum Assent: Equatable, Sendable {
  case send, delete, act, pay

  /// What to say to go ahead.
  public var words: String {
    switch self {
    case .send: return "send it"
    case .delete: return "delete it"
    case .act, .pay: return "do it"
    }
  }
  /// “Do it” covers whatever is shown. “Send it” only sends and “delete it” only deletes.
  public func approves(_ waiting: Assent?) -> Bool {
    self == .act || self == .pay || self == waiting
  }
}

/// Something a button does that is hard to take back. Swoop does these when the user's own words
/// ask for the same thing, and otherwise shows the step and asks. Words on a page never count.
public enum Deed: String, CaseIterable, Sendable {
  case pay, book, cart, delete, install, power, sign, run, accept, share, call, send, post, submit, confirm

  public var assent: Assent {
    switch self {
    case .send, .post, .submit, .share: return .send
    case .delete: return .delete
    case .pay: return .pay
    default: return .act
    }
  }

  /// What gives each one away in a button's name, the ones that matter most first.
  private static let names: [(Deed, [String])] = [
    (.delete, ["remove from cart", "remove from bag", "cancel subscription", "cancel order", "cancel plan"]),
    (.pay, [
      "buy", "purchase", "pay", "payment", "place order", "place your order", "order now", "submit order",
      "complete order", "send money", "transfer", "donate", "bid", "sell", "trade",
    ]),
    (.cart, ["checkout", "check out"]),
    (.delete, [
      "remove", "delete", "trash", "erase", "discard", "empty", "replace", "overwrite", "reset", "unsubscribe",
      "uninstall", "deactivate", "close account", "close my account", "clear history", "clear data", "clear all",
      "archive all",
    ]),
    (.install, ["install", "update now", "upgrade now"]),
    (.power, ["shut down", "restart", "force quit", "lock screen"]),
    (.sign, [
      "sign in", "log in", "login", "sign out", "log out", "logout", "sign up", "register", "create account",
      "create an account",
    ]),
    (.book, ["book", "reserve", "subscribe", "start trial", "start free trial", "renew"]),
    (.run, ["execute", "run", "launch", "build", "debug", "deploy", "merge", "push", "commit"]),
    (.accept, ["allow", "grant", "accept", "agree", "approve", "authorize", "unlock", "trust"]),
    (.share, ["share", "upload", "invite", "forward message"]),
    (.call, ["call", "start call", "join meeting", "record", "start recording"]),
    (.post, ["post", "publish", "tweet"]),
    (.submit, ["submit"]),
    (.send, ["send"]),
    (.confirm, ["confirm"]),
  ]
  /// What pressing this would do, or nil when it is an ordinary button.
  public static func of(_ label: String) -> Deed? {
    let name = " " + Rules.normal(label) + " "
    // “Don't Allow” allows nothing.
    guard !name.hasPrefix(" don t ") else { return nil }
    return names.first { $0.1.contains { name.contains(" " + $0 + " ") } }?.0
  }
  /// A button in a window of macOS itself that lets nothing through: a no, or only more about it.
  public static func refuses(_ label: String) -> Bool {
    let name = Rules.normal(label)
    return name.hasPrefix("don t ")
      || [
        "deny", "cancel", "no", "not now", "later", "close", "done", "help", "use password", "enter password", "more info", "learn more",
        "details", "show details", "hide details",
      ].contains(name)
  }
  /// “OK” and “Continue” do whatever the message above them says.
  public static func generic(_ label: String) -> Bool {
    [
      "ok", "okay", "yes", "continue", "proceed", "apply", "done", "next", "confirm", "go", "enable", "turn on",
      "turn off", "yes continue", "continue anyway", "open", "open anyway",
    ].contains(Rules.normal(label))
  }

  // MARK: Money

  private static let price =
    #"(?:(?:US|CA|A|NZ)?[$€£¥₹] ?\d[\d,]*(?:\.\d{1,2})?|\d[\d,]*\.\d{2} ?(?:USD|EUR|GBP|CAD|AUD|dollars)\b|\d[\d,]*(?:\.\d{1,2})? ?€)"#
  public static func amounts(in line: String) -> [String] {
    var found = [String]()
    var rest = line[...]
    while let hit = rest.range(of: price, options: .regularExpression) {
      found.append(rest[hit].trimmingCharacters(in: .whitespaces))
      rest = rest[hit.upperBound...]
    }
    return found
  }
  /// What a payment comes to, from the button, the line that says “total”, or the only price on
  /// the screen. Nil when that isn't clear, and then Swoop asks.
  public static func total(_ label: String, on lines: [String]) -> String? {
    if let own = amounts(in: label).last { return own }
    var totals = [String]()
    for (n, line) in lines.enumerated() {
      let words = " " + Rules.normal(line) + " "
      guard ["total", "amount due", "balance due", "you pay", "you ll pay", "to pay", "amount"].contains(where: { words.contains(" " + $0 + " ") }),
        !["subtotal", "sub total", "savings", "saved", "items", "minimum"].contains(where: { words.contains(" " + $0 + " ") })
      else { continue }
      // The price is often its own label, right after the word.
      if let price = amounts(in: line).last ?? (n + 1 < lines.count ? amounts(in: lines[n + 1]).first : nil) {
        totals.append(price)
      }
    }
    if !totals.isEmpty { return Set(totals).count == 1 ? totals[0] : nil }
    let all = Set(lines.flatMap(amounts))
    return all.count == 1 ? all.first : nil
  }
}

/// What the user's own words ask Swoop to do besides sending: delete, buy, install, sign out and
/// so on, and how many times. Sending has rules of its own in `Consent`.
public struct Asked: Equatable, Sendable {
  public let times: [Deed: Int]
  /// The words they asked with, to tell “delete the note” from “delete my account”.
  let words: Set<String>

  /// A step that already went through for this request.
  public struct Done: Equatable, Sendable {
    public let deed: Deed
    public let label: String
    public let dialog: Bool
    public init(_ deed: Deed, _ label: String, dialog: Bool = false) {
      self.deed = deed
      self.label = Rules.normal(label)
      self.dialog = dialog
    }
  }

  /// Later lines are what the user added while Swoop worked, so they can take something back.
  public static func read(_ said: String) -> Asked {
    var times = [Deed: Int]()
    var used = Set<String>()
    for line in said.components(separatedBy: "\n") {
      var order = line.lowercased().replacingOccurrences(of: "’", with: "'")
      if let start = order.range(of: Consent.content, options: .regularExpression) {
        order = String(order[..<start.lowerBound])
      }
      let plain = Rules.normal(order)
      // “Book a table for tomorrow” happens now. “Buy it tomorrow” doesn't.
      let books = plain.range(of: #"\b(?:book|reserve)\b"#, options: .regularExpression) != nil
      if Consent.pauses.contains(where: { plain.range(of: $0, options: .regularExpression) != nil })
        || Consent.depends(plain) || Consent.isLater(plain) && !books
      {
        times = [:]
        used = []
        continue
      }
      for clause in Consent.clauses(order) {
        let words = clause.split(separator: " ").map(String.init)
        if Consent.takesBack(clause) {
          times = [:]
          used = []
          continue
        }
        if let not = clause.range(of: #"\b(?:don t|dont|do not|never|without|not|instead of|rather than)\b"#, options: .regularExpression) {
          // “Install it but don't restart”.
          let after = String(clause[not.upperBound...])
          let refused = after.split(separator: " ").indices.flatMap { at in
            deeds(Array(after.split(separator: " ")[at...]).map(String.init))
          }
          if refused.isEmpty, words.count <= 3 { times = [:] }
          for deed in refused { times[deed] = nil }
          continue
        }
        let count = amount(words)
        let found = deeds(words, after: used)
        if !found.isEmpty { used.formUnion(words) }
        for deed in found { times[deed, default: 0] += deed == .delete ? count : 1 }
      }
    }
    return Asked(times: times, words: used)
  }

  /// Buttons that do more than their kind suggests, and the words that have to be in the request.
  /// The first ones also hold for the message of a dialog.
  private static let weighty: [(String, String)] = [
    (#"\b(?:delete|close|remove|deactivate|cancel|erase|disable) (?:\w+ ){0,3}accounts?\b"#, "account accounts"),
    (#"\b(?:cancel|end|stop) (?:\w+ ){0,3}(?:subscription|plan|membership)\b"#, "subscription subscriptions plan membership unsubscribe"),
    (#"\b(?:cancel|delete) (?:\w+ ){0,2}(?:order|reservation|booking|trip|flight)\b"#, "order orders reservation booking trip flight"),
    (#"\b(?:erase|format|wipe) (?:\w+ ){0,3}(?:mac|disk|disks|drive|volume|content|contents)\b"#, "mac disk drive volume computer laptop"),
    (#"\b(?:clear|delete|erase|remove|discard|archive|replace) (?:\w+ ){0,1}(?:all|everything|every|history|data)\b"#,
      "all everything every each both them these those history data two three four five six seven eight nine ten"),
    (#"\bempty (?:\w+ ){0,2}(?:trash|bin)\b"#, "trash bin empty"),
    (#"\b(?:delete|remove) (?:\w+ ){0,3}(?:permanently|forever|repository|repo|project|folder|library|database)\b"#,
      "permanently forever repository repo project folder library database trash"),
    ("^MESSAGE$", ""),
    (#"\breset\b"#, "reset defaults"), (#"\bunsubscribe\b"#, "unsubscribe"), (#"\buninstall\b"#, "uninstall remove delete rid"),
    (#"\bdeactivate\b"#, "deactivate"),
    (#"\b(?:sign up|register|create (?:an )?account)\b"#, "up register account"),
    (#"\b(?:sign out|log out|logout)\b"#, "out off logout"), (#"\b(?:sign in|log in|login)\b"#, "in into login on"),
    (#"\bshut down\b"#, "shut off power"), (#"\brestart\b"#, "restart reboot"), (#"\bforce quit\b"#, "force"),
    (#"\block screen\b"#, "lock"),
    (#"\bdeploy\b"#, "deploy"), (#"\bmerge\b"#, "merge"), (#"\bpush\b"#, "push"), (#"\bcommit\b"#, "commit"),
    (#"\bsell\b"#, "sell trade"), (#"\bbid\b"#, "bid"), (#"\bdonate\b"#, "donate give"),
    (#"\b(?:transfer|send money)\b"#, "transfer send give pay"),
    (#"\b(?:buy|purchase)\b"#, "buy purchase order pay checkout check trade"),
    (#"\b(?:checkout|check out)\b"#, "checkout check buy purchase order pay"),
    (#"\b(?:trial|subscribe)\b"#, "trial subscribe"), (#"\brenew\b"#, "renew"),
  ]
  /// “Delete the note” is not a yes to “Delete account”.
  func fits(_ label: String, message: String = "") -> Bool {
    let name = Rules.normal(label)
    let around = Rules.normal(message)
    var inMessage = true
    for (pattern, needed) in Self.weighty {
      if pattern == "^MESSAGE$" {
        inMessage = false
        continue
      }
      guard name.range(of: pattern, options: .regularExpression) != nil
        || inMessage && around.range(of: pattern, options: .regularExpression) != nil
      else { continue }
      if words.isDisjoint(with: needed.split(separator: " ").map(String.init)) { return false }
    }
    return true
  }

  /// Whether they asked for what this button does. `done` is what already went through and
  /// `message` is what the dialog around the button says.
  public func covers(
    _ deed: Deed, _ label: String, done: [Done] = [], dialog: Bool = false, message: String = ""
  ) -> Bool {
    guard fits(label, message: dialog ? message : "") else { return false }
    let name = Rules.normal(label)
    // “Delete this note?” right after the delete they asked for is still the same step.
    if dialog, let last = done.last, !last.dialog, last.deed == deed || deed == .confirm { return true }
    let before = done.filter { $0.deed == deed && !$0.dialog }
    switch deed {
    case .send, .post, .submit: return false
    case .cart: return times[.cart] != nil || times[.pay] != nil || times[.book] != nil
    case .delete, .share, .call, .confirm, .run: return before.count < times[deed] ?? 0
    // “Buy now” and then “Place order” is one purchase. “Place order” twice is two.
    case .pay, .book, .install, .sign, .accept, .power:
      return before.count < 2 * (times[deed] ?? 0) && before.filter { $0.label == name }.count < times[deed] ?? 0
    }
  }

  /// Whether their own words answer a window of macOS itself: “press allow”, “approve it” or “my password
  /// is …”. One yes is for one window, unless they said all of them. No label means typing in its box.
  /// `early` is what they said long before, for a timer or a watched window that starts by itself. Nobody
  /// may be there by then, and it can't have been about this window, so only what they said since counts.
  /// `window` is what macOS asks. “Enable dark mode in Slack” is no yes to whatever comes up meanwhile.
  public static func answers(_ said: String, _ label: String?, window: String? = nil, done: [Done] = [], early: String? = nil) -> Bool {
    let said = early.flatMap { said.hasPrefix($0) ? String(said.dropFirst($0.count)) : nil } ?? said
    guard !Consent.waits(said) else { return false }
    let name = label.map(Rules.normal) ?? ""
    let button = NSRegularExpression.escapedPattern(for: name) + (name == "return" ? "|enter" : "")
    func has(_ clause: String, _ pattern: String) -> Bool { clause.range(of: pattern, options: .regularExpression) != nil }
    var yes = 0
    for line in said.lowercased().components(separatedBy: "\n") {
      // “Open Sam's pull request and approve it” is about the pull request.
      var before = false
      for clause in Consent.clauses(line) {
        defer { before = true }
        if Consent.takesBack(clause) || has(clause, #"\b(?:don t|dont|do not|never|without|not)\b"#) {
          yes = 0
        } else if deeds(clause.split(separator: " ").map(String.init)).contains(.accept) && isAbout(clause, window ?? "", after: before)
          || !name.isEmpty && has(clause, #"^(?:press|click|hit|tap|push|choose|select|pick)(?: on)?(?: the)? (?:"# + button + #")\b"#)
          || window.map({ $0.range(of: #"pass(?:word|code)|\bPIN\b"#, options: [.regularExpression, .caseInsensitive]) != nil }) != false
            && has(clause, #"\b(?:password|passcode) (?:is|s)\b|^(?:enter|type|put|fill|use)\b.*\b(?:password|passcode)\b"#)
        {
          yes += has(clause, #"\b(?:all|every|everything|each|any|anything|whatever)\b"#) ? 30 : 1
        }
      }
    }
    return done.filter { $0.deed == .accept }.count < yes
  }

  /// Whether “allow …” is about the window itself: it says no more than “it” or “everything”, or only what the window
  /// says too, such as the name of the app and what that wants.
  private static func isAbout(_ clause: String, _ window: String, after other: Bool) -> Bool {
    let there = Set(Rules.normal(window).split(separator: " ").map(String.init))
    let same = ["mic": "microphone", "docs": "documents", "file": "files", "folders": "folder", "screenshots": "screen", "device": "devices", "notification": "notifications"]
    func says(_ word: String) -> Bool { there.contains(word) || same[word].map(there.contains) == true }
    let words = clause.split(separator: " ").dropFirst().map(String.init)
    guard words.allSatisfy({ bare.contains($0) || says($0) }) else { return false }
    // With something else named before, “it” is that, unless this speaks of the window or of what it asks.
    return !other || words.contains { asking.contains($0) || !bare.contains($0) }
  }
  private static let asking = Set(
    "asks ask asked asking wants want needs need comes come came pops popped shows appears window windows dialog dialogs box popup popups pop ups prompt prompts question questions permission permissions macos"
      .split(separator: " ").map(String.init))
  private static let bare = Set(
    "it its this that them these those they one ones all both any anything every everything each whatever what which who the a an to for of in on from with by at as me my i you your please now again once always just also too right away ahead and or so asks ask asked asking wants want needs need comes come came up through pops popped shows appears window windows dialog dialogs box popup popups pop ups prompt prompts question questions request requests permission permissions access button buttons macos mac os system apple s is are be if when until use using see seeing read reading open look hear"
      .split(separator: " ").map(String.init))

  /// Whether this is the password they gave, as in “my password is …”.
  public static func isPassword(_ text: String, in said: String) -> Bool {
    guard text.count > 2, let place = said.range(of: text) else { return false }
    let before = said[..<place.lowerBound].components(separatedBy: "\n").last!.lowercased().suffix(60)
    guard let word = before.range(of: #"\b(?:password|passcode)\b"#, options: [.regularExpression]) else { return false }
    return before[word.upperBound...].range(of: #"\b(?:user ?name|name|email|account|login)\b"#, options: .regularExpression) == nil
  }

  // MARK: Reading the words

  private static let verbs: [String: [Deed]] = [
    "delete": [.delete], "remove": [.delete], "trash": [.delete], "erase": [.delete], "discard": [.delete],
    "empty": [.delete], "clear": [.delete], "reset": [.delete], "unsubscribe": [.delete], "uninstall": [.delete],
    "deactivate": [.delete], "cancel": [.delete], "replace": [.delete], "overwrite": [.delete],
    "buy": [.pay], "purchase": [.pay], "order": [.pay], "pay": [.pay], "donate": [.pay], "bid": [.pay],
    "transfer": [.pay], "sell": [.pay], "trade": [.pay], "tip": [.pay], "checkout": [.pay],
    "book": [.book, .pay], "reserve": [.book, .pay], "subscribe": [.book, .pay], "renew": [.book, .pay],
    "upgrade": [.install, .book], "install": [.install], "download": [.install], "reinstall": [.install], "update": [.install],
    "login": [.sign], "logout": [.sign], "register": [.sign],
    "accept": [.accept], "agree": [.accept], "allow": [.accept], "approve": [.accept], "authorize": [.accept],
    "grant": [.accept], "trust": [.accept], "unlock": [.accept], "enable": [.accept],
    "run": [.run], "execute": [.run], "build": [.run], "debug": [.run], "deploy": [.run], "merge": [.run],
    "push": [.run], "commit": [.run], "launch": [.run],
    "restart": [.power], "reboot": [.power], "sleep": [.power],
    "share": [.share], "upload": [.share], "invite": [.share], "forward": [.share], "airdrop": [.share],
    "call": [.call], "facetime": [.call], "dial": [.call], "record": [.call], "join": [.call],
    "confirm": [.confirm],
  ]
  /// “Pay attention”, “order them by date” and “call it Budget” aren't orders.
  private static let things: [String: Set<String>] = [
    "call": ["it", "this", "that", "them", "me", "the"], "delete": ["key", "button"], "sell": ["me", "us"],
    "allow": ["me", "us"], "trust": ["me", "us"], "share": ["your"],
    "order": ["number", "history", "status"], "run": ["through", "me", "by", "a"], "book": ["club", "title", "list", "marks", "mark"],
    "record": ["label", "that", "player", "what"], "push": ["back", "it", "the"],
    "update": ["me", "us"], "build": ["me", "a", "on"], "upgrade": ["options"],
  ]
  /// These verbs have everyday meanings, so they only count with one of these words.
  private static let objects: [String: String] = [
    "clear": "trash history cache cart data notifications downloads list all everything conversation chat recents clipboard",
    "reset": "settings everything all app preferences defaults",
    "update": "app apps software mac macos system everything version extension extensions plugin plugins driver",
    "restart": "mac macbook computer laptop machine system", "reboot": "mac macbook computer laptop machine system",
    "sleep": "mac macbook computer laptop", "join": "meeting call zoom room session channel server group class lecture meet",
    "trade": "share shares stock stocks option options contract contracts", "transfer": "money dollars bucks euros pounds funds",
  ]
  private static let phrases: [(String, [Deed])] = [
    (#"^get rid of\b"#, [.delete]), (#"^throw (?:\w+ ){0,4}(?:away|out)\b"#, [.delete]),
    (#"^(?:move|put|drag) (?:\w+ ){1,6}(?:in|to|into) (?:the )?trash\b"#, [.delete]),
    (#"^close (?:\w+ ){0,3}account\b"#, [.delete]),
    (#"^place (?:\w+ ){0,3}order\b"#, [.pay]), (#"^check out(?! (?:this|the|that|my|how|what|if)\b)"#, [.pay]),
    (#"^(?:send|give) (?:\w+ ){0,3}(?:\d+ (?:dollars|bucks|euros|pounds)|money)\b"#, [.pay]),
    (#"^add (?:\w+ ){0,8}(?:cart|bag|basket)\b"#, [.cart]),
    (#"^(?:sign|log) (?:\w+ ){0,2}(?:in|out|up|into|off)\b"#, [.sign]),
    (#"^(?:create|make|open) (?:\w+ ){0,3}account\b"#, [.sign]),
    (#"^give (?:\w+ ){0,4}(?:access|permission|permissions)\b"#, [.accept]),
    (#"^(?:shut|power|turn) (?:down|off)(?: (?:my|the|this))?(?: (?:mac|macbook|computer|laptop))?$"#, [.power]),
    (#"^shut (?:\w+ ){0,3}down\b"#, [.power]), (#"^force quit\b"#, [.power]),
    (#"^lock (?:my |the |this )?(?:mac|screen|computer|laptop)\b"#, [.power]),
    (#"^put (?:my |the |this )?(?:mac|computer|laptop) to sleep\b"#, [.power]),
  ]
  /// It has to begin with the verb, so “how do I delete it” and “if it's cheap buy it” don't count.
  private static func deeds(_ words: [String], after used: Set<String> = []) -> [Deed] {
    guard let first = words.first else { return [] }
    let next = words.count > 1 ? words[1] : ""
    let clause = words.joined(separator: " ")
    if ["press", "click", "hit", "tap", "choose", "select", "pick", "push"].contains(first), words.count > 1,
      let named = Deed.of(words.dropFirst().joined(separator: " "))
    {
      return [named]
    }
    for (pattern, deeds) in phrases where clause.range(of: pattern, options: .regularExpression) != nil { return deeds }
    if first == "cancel", next.isEmpty || ["that", "it", "this"].contains(next) { return [] }
    if first == "order", words.contains("by") { return [] }
    // “Pay close attention”, “replace red with blue”, “remove the bold”: about something else.
    if first == "pay", words.contains("attention") { return [] }
    if first == "replace", words.contains("with") { return [] }
    if first == "remove", !Set(words).isDisjoint(with: ["bold", "italics", "italic", "underline", "formatting", "highlight", "filter", "filters", "spaces"]) {
      return []
    }
    if let needed = objects[first], words.count > 1 || ["clear", "reset", "sleep"].contains(first),
      Set(words).isDisjoint(with: needed.split(separator: " ").map(String.init)),
      !(["transfer", "trade"].contains(first) && words.contains { $0.contains(where: \.isNumber) }),
      // “Update my mac and restart it”.
      !(next == "it" && !used.isDisjoint(with: needed.split(separator: " ").map(String.init))),
      !(first == "update" && words.count == 2 && !["me", "us", "it", "this", "that"].contains(next))
    {
      return []
    }
    guard let found = verbs[first], things[first]?.contains(next) != true else { return [] }
    return found
  }
  /// How many things a delete is about: “the last three emails”, “both”, “all of them”.
  private static func amount(_ words: [String]) -> Int {
    let numbers = ["two": 2, "both": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]
    if !Set(words).isDisjoint(with: ["all", "every", "everything", "each", "them", "these", "those"]) { return 30 }
    return words.compactMap { numbers[$0] ?? ($0.count < 3 ? Int($0) : nil) }.filter { (1...30).contains($0) }.max() ?? 1
  }
}
