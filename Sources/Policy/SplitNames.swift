import Foundation

/// Names that fall apart into ordinary words when they are heard. “OpenClaw” comes out as “open
/// claw” or “open clau”, “README” as “read me” or “ree adane”, and “Noctal” as “noctil” or “not all”.
/// The words around them tell which one was meant, so “open Claude” and “read me my messages” stay as they are.
public enum SplitNames {
  /// `names` are the ones this person uses. In a command, “open” is mostly what to do.
  public static func mend(_ text: String, names: [String], commanding: Bool) -> String {
    let own = names.contains("Noctal")
    return text.components(separatedBy: "\n").map { line in
      let line = opens(readme(line), names: names, commanding: commanding)
      return own ? noctal(line, commanding: commanding) : line
    }.joined(separator: "\n")
  }

  // MARK: Noctal

  /// Swoop's own part has a name that is no word. It is heard as “Noctil”, “Noctilux” or, with “on” after it, “Noctilon”, and hardly
  /// anybody says those on purpose, except for Leica's lens. “Nocturne”, “knock tall” and “not all” mean something, so they count only
  /// in a command that fits nothing else.
  public static func noctal(_ text: String, commanding: Bool) -> String {
    guard text.range(of: "no", options: .caseInsensitive) != nil else { return text }
    return (commanding ? misheard + commands : misheard).reduce(text) { text, rule in
      rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
    }
  }
  private static let misheard: [(NSRegularExpression, String)] = [
    (#"\bk?no(?:c|k|ck)t[aeiou]l{1,2}[ -]?on\b"#, "Noctal on"),
    (#"\bk?no(?:c|k|ck)t(?:[aei]l{1,2}e?|[ou]l{1,2}|le)\b"#, "Noctal"),
    (#"(?<!\bleica )\bk?no(?:c|k|ck)t[aei]l+ux\b(?!-| (?:lens|\d|f\b))"#, "Noctal"),
  ].map { (try! NSRegularExpression(pattern: "(?i)" + $0.0), $0.1) }
  private static let commands: [(NSRegularExpression, String)] = {
    let near = #"nocta|nocturn(?:e|al)|k?no(?:ck|g)(?:s|ed)? ?(?:tall?|all|pull|ball)"#
    let after = #"\s+(?:for|until|till|while|and|then|now|please|again)\b"#
    // “Turn on not all, just one” goes on after the comma.
    let sounds = [(near + "|k?no(?:x|cks|ks) ?(?:hall|all?|el|le)", #"(?=\s*(?:[.!?,;]|$)|\#(after))"#), ("not ?(?:tall|all|tool)", #"(?=\s*(?:[.!?]|$)|\#(after))"#)]
    return (sounds.flatMap { name, end in
      [
        (#"\b((?:turn|switch)(?:ing)? (?:on|off)) (?:\#(name))\#(end)"#, "$1 Noctal"),
        (#"\b(turn|switch|keep) (?:\#(name)) (on|off|running)\#(end)"#, "$1 Noctal $2"),
        (#"(^|[.!?,;] |\b(?:and|then|swoop|hey|ok|okay) )(is) (?:\#(name)) ((?:still )?(?:on|off|running|active))\#(end)"#, "$1$2 Noctal $3"),
        (#"\b((?:how long|until when|till when|when) (?:does|will|is)) (?:\#(name))(?= (?:stay|be|on|run|stop|end|turn))"#, "$1 Noctal"),
        (#"\b((?:open|show|bring up|pull up)(?: me)?(?: the| my)?) (?:\#(name))(?=(?:['’]s)? (?:settings|preferences|options|(?:token )?usage|chats|pairing)\b)"#, "$1 Noctal"),
      ]
    } + [
      (#"\b(keep) (?:k?no(?:x|cks)[ae]l+ ?on)(?=\#(after))"#, "$1 Noctal on"),
      (#"\b((?:open|show|launch|go to|bring up|pull up)(?: me)?(?: up)?(?: the| my)?) (?:\#(near)|k?nox(?:el|le| ?all))(?=(?: app)?\#(sounds[0].1))"#, "$1 Noctal"),
      (#"\b(start|stop|quit|exit|close) (?:nocta|nocturnal|k?nock ?tall?)\#(sounds[0].1)"#, "$1 Noctal"),
    ]).map { (try! NSRegularExpression(pattern: "(?i)" + $0.0), $0.1) }
  }()

  // MARK: README

  private static let object = #"(?!\s+(?:a|an|the|my|your|his|her|our|their|some|every|each|aloud|out|back|again|what|those|these)\b)"#
  private static let rules: [(NSRegularExpression, String)] = [
    // Nobody says these on purpose.
    (#"\b(?:ree[ -]?a[ -]?d[ae]+[nm]e?|ree[ -]?ad[ -]?(?:a[ -]?)?m[ie]|reed[ -]?me|read[ -]?mi|readem|re[ -]admi|readme)\b"#, "README"),
    // “the read me”, “update read me”, but not “the friend that read me a story”.
    (
      #"\b((?:the|a|an|this|that|its|our|their|your|my|his|her|new|old|main|whole|entire|short|good|project|repo|repository|github|edit|update|open|check|fix|write|rewrite|find|create|change|delete|called|named|in|of|from|into|[\p{L}]+['’]s)\s+)read[ -]?me\b"#
        + object, "$1README"
    ),
    (#"\bread[ -]?me(?=\s+file\b(?!\s+(?:names?|numbers?|sizes?|\d|one|two|three)))"#, "README"),
    (#"\bread[ -]?me\s*(?:\.|dot|point)\s*(?:md|m d)\b"#, "README.md"),
    (#"\bread read[ -]?me\b(?=\s*(?:[.!?,]|$)|\s+(?:for|of|from|in|file)\b)"#, "read README"),
    (#"\bREADME\s*(?:dot|point)\s*(?:md|m d)\b"#, "README.md"),
  ].map { (try! NSRegularExpression(pattern: "(?i)" + $0.0), $0.1) }
  private static func readme(_ text: String) -> String {
    guard text.range(of: "(?i)re", options: .regularExpression) != nil else { return text }
    return rules.reduce(text) { text, rule in
      rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
    }
  }

  // MARK: OpenClaw

  /// Before “open” as something to do. After any other word it is part of a name.
  private static let leads: Set<String> = [
    "you", "please", "to", "and", "then", "now", "just", "swoop", "ok", "okay", "hey", "also", "first", "next", "again", "yes", "no", "so", "me", "i", "we",
    "can", "could", "would", "will", "should", "let", "s", "it", "or", "that", "but", "not", "don't", "never", "ll",
  ]
  private static func opens(_ text: String, names: [String], commanding: Bool) -> String {
    // “OpenClaw”, and not “Open WebUI”, which is two words anyway.
    let known = names.compactMap { name -> (name: String, rest: String)? in
      guard name.hasPrefix("Open"), name.count > 6, name.dropFirst(4).first?.isUppercase == true, name.allSatisfy(\.isLetter) else { return nil }
      return (name, String(name.dropFirst(4)).lowercased())
    }
    guard !known.isEmpty, text.range(of: "open", options: .caseInsensitive) != nil else { return text }
    var words = text.components(separatedBy: " ")
    var i = 0
    while i < words.count {
      defer { i += 1 }
      let (head, core, tail) = parts(words[i])
      let lower = core.lowercased()
      if lower.hasPrefix("open"), lower.count > 5, let found = known.first(where: { alike(String(lower.dropFirst(4)), $0.rest) }) {
        words[i] = head + found.name + tail
        continue
      }
      guard lower == "open", tail.isEmpty || tail == "-", i + 1 < words.count else { continue }
      let next = parts(words[i + 1])
      let before = i > 0 ? words[i - 1] : ""
      // “Open open claw”. The name can come out as “Claude” here, but “open, open Claude” is only somebody starting over.
      let doubled = parts(before).core.lowercased() == "open" && parts(before).tail.isEmpty
      guard let found = known.first(where: { alike(next.core.lowercased(), $0.rest) || doubled && close(next.core.lowercased(), $0.rest) }) else { continue }
      let verb = !doubled && (i == 0 || before.last.map { ".!?:,;".contains($0) } == true || leads.contains(parts(before).core.lowercased().replacingOccurrences(of: "’", with: "'")))
      if verb {
        // In dictated text it could be about a real claw.
        guard commanding else { continue }
        words[i + 1] = next.head + found.name + next.tail
      } else {
        words[i] = head + next.head + found.name + next.tail
        words.remove(at: i + 1)
      }
    }
    return words.joined(separator: " ")
  }
  private static func parts(_ word: String) -> (head: String, core: String, tail: String) {
    let head = word.prefix { !$0.isLetter }
    let tail = String(word.dropFirst(head.count).reversed().prefix { !$0.isLetter }.reversed())
    var core = String(word.dropFirst(head.count).dropLast(tail.count))
    for end in ["'s", "’s"] where core.hasSuffix(end) {
      core = String(core.dropLast(2))
      return (String(head), core, end + tail)
    }
    return (String(head), core, tail)
  }
  /// “clau”, “clu” and “clew” for “claw”, but not “call”, “clay” or “Claude”.
  private static func alike(_ word: String, _ rest: String) -> Bool {
    guard word.count > 2, abs(word.count - rest.count) < 3, start(word) == start(rest) else { return false }
    return Vault.sound(word) == Vault.sound(rest) && !["clay", "cloy", "clue", "clean"].contains(word)
  }
  /// The same with one more sound at the end: “clog”, “clawed”.
  private static func close(_ word: String, _ rest: String) -> Bool {
    word.count > 2 && start(word) == start(rest) && String(Vault.sound(word).dropLast()) == Vault.sound(rest)
  }
  private static func start(_ word: String) -> String {
    String(word.prefix { !"aeiouy".contains($0) }).replacingOccurrences(of: "c", with: "k")
  }
}

/// Names that a voice says wrong when it reads them as they are written.
public enum Aloud {
  private static let rules: [(NSRegularExpression, String)] = [
    (#"\bREADME(?:\.md)?\b"#, "read me"), (#"\bRead[Mm]e(?:\.md)?\b"#, "read me"), (#"\breadme(?:\.md)?\b"#, "read me"), (#"\bOpen(Claw|AI)\b"#, "Open $1"),
  ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }
  public static func text(_ text: String) -> String {
    rules.reduce(text) { text, rule in
      rule.0.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: rule.1)
    }
  }
}
