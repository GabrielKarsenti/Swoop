import Foundation

/// Rules for a live chat that Swoop carries on for the user, such as a company's support chat.
public enum Chats {
  private static let asks = [
    "start the chat", "start chatting", "start that chat", "start this chat", "do the chat", "do this chat",
    "do that chat", "run the chat", "handle the chat", "handle this chat", "take over the chat",
    "take over this chat", "have the chat", "carry on the chat", "continue the chat", "continue this chat",
    "keep the chat going", "keep chatting", "finish the chat", "finish this chat", "resume the chat",
    "chat for me", "chat with", "chatting with", "chat to them", "live chat", "support chat",
    "talk to support", "talk to customer", "talk to the agent", "talk to an agent", "talk to the support",
    "talk to them for me", "talk with support", "talk with them for me", "talk with the agent",
    "speak to support", "speak with support", "message support", "contact support", "ask support",
    "keep talking to", "keep replying", "keep answering", "keep responding", "answer them for me",
    "reply to them for me", "reply for me", "respond for me", "go back and forth", "message back and forth",
    "have a conversation with", "have the conversation", "continue the conversation",
    "keep the conversation going", "do the talking",
  ]
  private static let firmly = [
    "for me", "keep", "until i", "till i", "continuously", "back and forth", "on my behalf", "the whole",
    "start to finish", "take over",
  ]
  /// Whether these words ask Swoop to hold a conversation by itself. That covers the messages in
  /// that one chat. `personal` is an app for writing to friends, where it takes clearer words.
  public static func asked(_ said: String, personal: Bool = false) -> Bool {
    let text = " " + Rules.normal(said) + " "
    func has(_ phrases: [String]) -> Bool { phrases.contains { text.contains(" " + $0 + " ") } }
    // Swoop asks “Say start the chat”, so a no or a question about it must not start one.
    if has([
      "don t chat", "don t start", "do not start", "do not chat", "not chat", "don t talk", "don t reply",
      "don t message", "don t contact", "should i", "how do i", "how can i", "what is", "never chat",
      "don t answer", "don t respond",
    ]) {
      return false
    }
    return has(asks) && (!personal || has(firmly))
  }
  /// Apps for writing to people the user knows.
  public static func personal(_ bundle: String, _ host: String?) -> Bool {
    if [
      "com.apple.MobileSMS", "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.hnc.Discord",
      "com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.facebook.archon", "com.apple.mail",
      "org.whispersystems.signal-desktop",
    ].contains(bundle) {
      return true
    }
    guard let host = host?.lowercased() else { return false }
    return [
      "messenger.com", "instagram.com", "facebook.com", "web.whatsapp.com", "discord.com", "slack.com",
      "linkedin.com", "x.com", "teams.microsoft.com", "mail.google.com", "messages.google.com",
      "tinder.com", "hinge.co", "reddit.com", "web.telegram.org", "snapchat.com", "tiktok.com",
    ].contains { host == $0 || host.hasSuffix("." + $0) }
  }

  private static func numbers(_ text: String) -> [String] {
    // “12-34 5678” is one number.
    var found = [String]()
    var now = ""
    var gap = 0
    for letter in text {
      if letter.isASCII, letter.isNumber {
        now.append(letter)
        gap = 0
      } else if !now.isEmpty {
        gap += 1
        if gap > 1 || !" -.()/".contains(letter) {
          found.append(now)
          now = ""
          gap = 0
        }
      }
    }
    return now.isEmpty ? found : found + [now]
  }
  /// Why Swoop won't send this message by itself, or nil when it may. `known` is what the user
  /// said and what the chat already shows.
  public static func problem(_ message: String, known: String, said: String = "") -> String? {
    if message.isEmpty { return "That message is empty." }
    if message.count > 1500 { return "Keep a chat message under 1,500 characters." }
    let words = " " + Rules.normal(message) + " "
    // What the user gave for this chat themselves is theirs to pass on.
    let own = Set(said.lowercased().split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) })
    let told = message.lowercased().components(separatedBy: " is ").dropFirst().compactMap { part in
      part.split(whereSeparator: \.isWhitespace).first?.trimmingCharacters(in: .punctuationCharacters)
    }
    let isGiven = !told.isEmpty && told.allSatisfy(own.contains)
    // “I won't share my password” is fine. “My password is” is not.
    for secret in [
      "password", "passcode", "pin", "code", "security code", "verification code", "ssn",
      "social security number", "card number", "account number", "routing number", "cvv",
    ] where !isGiven && (words.contains(" my " + secret + " is ") || words.contains(" " + secret + " is ")
      && numbers(message).contains(where: { $0.count > 2 }))
    {
      return "Passwords, codes and ID, card or account numbers are for the user to type. Use ask."
    }
    let given = Set(numbers(known))
    // A year is no secret.
    let years = numbers(message).filter { $0.count == 4 && ($0.hasPrefix("19") || $0.hasPrefix("20")) }
    for number in numbers(message) where number.count >= 4 && !given.contains(number) && !years.contains(number) {
      return "The user never gave the number " + number + ". Use ask to get it."
    }
    for phrase in [
      "i agree", "i authorize", "i authorise", "i consent", "i accept", "i approve", "please transfer",
      "please sell", "please buy", "go ahead and transfer", "go ahead and close", "please close my account",
      "i confirm that i am", "i am the account holder", "i m the account holder", "i am a human",
      "i m a human", "i am a real person", "i m a real person", "i am not a bot", "i m not a bot",
    ] where words.contains(" " + phrase + " ") && !(" " + Rules.normal(known) + " ").contains(" " + phrase + " ")
      && !Self.allows(phrase, said: said)
    {
      return "“" + phrase.replacingOccurrences(of: " m ", with: "’m ") + "” is for the user to decide. Use ask."
    }
    return nil
  }

  /// “Agree to their offer” lets Swoop write “I agree”. Nothing lets it claim to be a person.
  private static func allows(_ phrase: String, said: String) -> Bool {
    let asked = Asked.read(said).times
    if phrase.hasPrefix("please close") || phrase == "go ahead and close" { return asked[.delete] != nil }
    if ["transfer", "sell", "buy"].contains(where: phrase.hasSuffix) { return asked[.pay] != nil }
    return ["i agree", "i authorize", "i authorise", "i consent", "i accept", "i approve"].contains(phrase)
      && asked[.accept] != nil
  }

  /// Hide a code or account number that the other side writes, but keep the words around it.
  public static func redact(_ line: String) -> String {
    guard !Access.allows(.secrets), ActionPolicy.sensitive(line) || line.lowercased().contains("code"),
      numbers(line).contains(where: { $0.count >= 4 })
    else { return line }
    return String(line.map { $0.isNumber ? "•" : $0 })
  }

  private static func isTime(_ text: String) -> Bool {
    text.range(
      of:
        #"^(sent |delivered |read |seen |today |yesterday |at )*(\d{1,2}( \d{2}){0,2}( ?[ap] ?m)?|just now|now|(a|an|\d+) ?(s|sec|secs|seconds?|m|min|mins|minutes?|h|hr|hrs|hours?|d|days?)( ago)?|today|yesterday)$"#,
      options: .regularExpression) != nil
  }
  private static let marks: Set<String> = [
    "sent", "delivered", "read", "seen", "you", "you said", "you wrote", "me", "today", "yesterday", "new",
    "new message", "new messages", "sending", "copy", "like", "reply", "online", "active now", "away",
  ]
  /// Not a message: a time, “Delivered”, a price that ticks.
  public static func noise(_ line: String) -> Bool {
    let text = Rules.normal(line)
    if text.isEmpty { return !line.contains { $0.unicodeScalars.contains { $0.properties.isEmojiPresentation } } }
    return marks.contains(text) || isTime(text) || !text.contains(where: \.isLetter) && text.count < 4
  }
  /// “Sam is typing…”
  public static func isTyping(_ line: String) -> Bool {
    let text = " " + Rules.normal(line) + " "
    return text.split(separator: " ").count <= 7
      && [" is typing ", " are typing ", " typing ", " is writing ", " is thinking "].contains { text.contains($0) }
      && ![" i ", " you ", " try ", " stop "].contains { text.contains($0) }
  }
}

/// What has been said in a live chat. It compares readings of the window, on this Mac, and
/// returns only what is new.
public struct ChatLog: Sendable {
  public struct Line: Equatable, Sendable {
    public let mine: Bool
    public let text: String
  }
  public private(set) var lines = [Line]()
  /// How often each line has been on screen at once.
  private var seen = [String: Int]()
  private var shapes = Set<String>()
  /// Swoop's own messages that haven't shown up in the window yet.
  private var own = [String]()
  /// New words that may still be growing.
  private var fresh = [String]()
  private var changed = 0.0
  public private(set) var typing = false
  /// Messages sent since the other side last wrote.
  public private(set) var unanswered = 0
  public init() {}

  private static func shape(_ key: String) -> String {
    key.filter { !$0.isNumber }.split(separator: " ").joined(separator: " ")
  }
  private static func count(_ lines: [String]) -> [String: Int] {
    lines.reduce(into: [:]) { $0[Rules.normal($1), default: 0] += 1 }
  }
  /// Everything on screen before the first message is old news.
  public mutating func start(with lines: [String]) {
    for (key, n) in Self.count(lines) { seen[key] = max(seen[key] ?? 0, n) }
    shapes.formUnion(seen.keys.filter { $0.contains(where: \.isNumber) }.map(Self.shape))
  }
  public mutating func sent(_ text: String) {
    lines.append(Line(mine: true, text: text))
    own += text.split(whereSeparator: \.isNewline).map { Rules.normal(String($0)) }.filter { !$0.isEmpty }
    unanswered += 1
  }
  /// The new messages, once they have stopped changing for a moment. Empty while there are none
  /// or while the other side is still writing.
  public mutating func read(_ now: [String], at seconds: Double, quiet: Double = 1.6) -> [String] {
    typing = now.contains(where: Chats.isTyping)
    let counts = Self.count(now)
    var used = [String: Int]()
    var mine = own
    var found = [String]()
    for line in now where !Chats.noise(line) && !Chats.isTyping(line) {
      let key = Rules.normal(line)
      used[key, default: 0] += 1
      // The newest copies are the ones past the number seen before.
      guard (counts[key] ?? 0) > (seen[key] ?? 0), used[key]! > (seen[key] ?? 0) else { continue }
      if let i = mine.firstIndex(where: { $0 == key || key.split(separator: " ").count > 3 && $0.contains(key) }) {
        // A long message of ours may be drawn in several pieces.
        if mine[i] == key { mine.remove(at: i) }
        continue
      }
      if key.contains(where: \.isNumber), shapes.contains(Self.shape(key)) { continue }
      found.append(line)
    }
    if found != fresh {
      fresh = found
      changed = seconds
      return []
    }
    guard !found.isEmpty, seconds - changed >= quiet, !typing || seconds - changed > 20 else { return [] }
    start(with: now)
    own = mine
    fresh = []
    unanswered = 0
    lines += found.map { Line(mine: false, text: $0) }
    return found
  }
  /// The other side keeps sending the same thing, as a stuck bot does.
  public var stuck: Bool {
    let theirs = lines.filter { !$0.mine }.suffix(4).map { Rules.normal($0.text) }
    return theirs.count == 4 && Set(theirs).count == 1
  }
  /// Short capitalized lines that come back, each time right above a message.
  private var labels: Set<String> {
    var counts = [String: Int]()
    var loose = Set<String>()
    for (n, line) in lines.enumerated()
    where !line.mine && line.text.first?.isUppercase == true && line.text.split(separator: " ").count <= 3
      && !line.text.contains(where: { ".!?,".contains($0) })
    {
      counts[line.text, default: 0] += 1
      if n + 1 == lines.count || lines[n + 1].mine { loose.insert(line.text) }
    }
    return Set(counts.filter { $0.value > 1 }.keys).subtracting(loose)
  }
  /// The end of the conversation, as much as fits.
  /// `tidy` leaves out the name some chats repeat above every message.
  public func tail(
    _ limit: Int, mine: String = "You", theirs: String = "Them", apart: String = "\n", tidy: Bool = false
  ) -> String {
    var kept = [String]()
    var left = limit
    let names = tidy ? labels : []
    for line in lines.reversed() where line.mine || !names.contains(line.text) {
      let text = (line.mine ? mine : theirs) + ": " + line.text
      left -= text.count + apart.count
      guard left >= 0 || kept.isEmpty else { break }
      kept.append(String(text.suffix(max(limit, 40))))
    }
    return kept.reversed().joined(separator: apart)
  }
}
