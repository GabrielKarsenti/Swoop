import Foundation

/// A word the person teaches by saying it: “My last name is spelled K-O-R…”, “it’s Korsendi, not
/// Corcendi”, “when I say slew I mean Swoop”, “add Piotroski to my words”.
public struct Spelling: Equatable, Sendable {
  public let right: String
  /// What was heard instead, when that was part of the sentence.
  public let wrong: String?
  public init(_ right: String, wrong: String? = nil) { (self.right, self.wrong) = (right, wrong) }

  private static func match(_ pattern: String, _ text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: "(?i)^(?:" + pattern + ")$"),
      let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { return nil }
    return (0..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { Feedback.trimmed(String(text[$0])) } ?? "" }
  }
  private static let word = #"[\p{L}\p{N}][\p{L}\p{N}.'’&*-]*(?: [\p{L}\p{N}][\p{L}\p{N}.'’&*-]*){0,2}"#
  /// Three or more letters said one by one, with “double O” for two.
  private static let letters =
    #"(?<![\p{L}'’])(?:double[\s-]+)?\p{L}(?:[\s\-.,]+(?:double[\s-]+)?\p{L}){2,}(?![\p{L}'’])"#

  /// `known` are names the person uses already, and `isWord` tells an ordinary word.
  public static func parse(_ raw: String, known: [String] = [], isWord: (String) -> Bool = { _ in false }) -> Spelling? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
    guard text.count <= 200, !text.hasSuffix("?") else { return nil }
    if let body = match(#"(?:hey )?swoop[,]?\s+(?!is\b|not\b)(.+)"#, text) { text = body[1] }
    text = text.replacingOccurrences(
      of: #"(?i)^(?:(?:no|okay|ok|so|and|please|remember(?! (?:the|this|my) (?:new )?(?:word|name)\b)(?: that)?|by the way|actually)[,.]?\s+)+"#, with: "", options: .regularExpression)
    if let spelled = spelled(text) { return spelled }
    let bare = Feedback.trimmed(text)
    func good(_ name: String) -> Bool { name.contains(where: \.isLetter) && name.count > 1 && name.count <= 40 }
    // “It's Korsendi, not Corcendi.”
    if let found = match(
      #"(?:it's|it is|that's|i said|i meant|i mean|it should be|the word is|the name is|my (?:\w+ )?name is)( spelled| written)? ("# + word + #"),? (?:and )?not (?:like )?("# + word + ")",
      bare), good(found[2]), good(found[3]), Rules.normal(found[2]) != Rules.normal(found[3])
    {
      let (right, wrong) = (found[2], found[3])
      let sure = !found[1].isEmpty || known.contains { $0.lowercased() == right.lowercased() } || alike(right, wrong)
      return sure ? Spelling(named(right), wrong: wrong) : nil
    }
    // “When I say slew, I mean Swoop.” A command after “I mean” is a shortcut and not a word.
    if let found = match(
      #"(?:when|whenever|if) (?:i say|you hear|it says|you write|you type) ("# + word + #"),? (?:(?:i|it|that|they) (?:mean|means)|(?:please )?(?:write|type|spell)(?: it| that)?|it's|that's)(?: as| like)? ("# + word + ")",
      bare), good(found[1]), good(found[2])
    {
      let sure = known.contains { $0.lowercased() == found[2].lowercased() } || alike(found[1], found[2]) || match(#".*\b(?:write|type|spell)\b.*"#, bare) != nil
      return sure ? Spelling(named(found[2]), wrong: found[1]) : nil
    }
    // “Add Piotroski to my words.”
    if let found = match(
      #"(?:add|put|save) (?:the (?:word|name) )?("# + word + #") (?:to|in|into) (?:my|your|the)(?: swoop)? (?:words|word list|dictionary|vocabulary|list of words|words to remember)"#, bare)
      ?? match(#"(?:learn|remember|know|save|add) (?:the|this|my) (?:new )?(?:word|name) ("# + word + ")", bare), good(found[1])
    {
      return Spelling(named(found[1]))
    }
    return nil
  }
  private static func spelled(_ text: String) -> Spelling? {
    guard let place = text.range(of: letters, options: [.regularExpression, .caseInsensitive]) else { return nil }
    let before = Feedback.trimmed(String(text[..<place.lowerBound]))
    let after = Feedback.trimmed(String(text[place.upperBound...]))
    let intro = match(
      #"(?:.* )?(?:spelled|spelt|spell|spelling|written|write|name|word)(?: .*)?|(?:it's|it is|that's|that is)(?: like)?|"#, before) != nil
    guard intro, after.isEmpty || match(#"(?:okay|ok|please|thanks|thank you|not .*|for .*)"#, after) != nil else { return nil }
    var name = ""
    var twice = false
    for part in text[place].components(separatedBy: CharacterSet(charactersIn: " -.,\t\n")) where !part.isEmpty {
      if part.lowercased() == "double" { twice = true; continue }
      name += twice ? part + part : part
      twice = false
    }
    let right = name.prefix(1).uppercased() + name.dropFirst().lowercased()
    // The word as it was heard, somewhere else in the sentence.
    let rest = (before + " " + after).split(whereSeparator: { !$0.isLetter && $0 != "'" && $0 != "-" }).map(String.init)
    let heard = match(#"(?:how (?:do )?(?:you|to) )?(?:spell )?(?:the (?:word|name) )?(\p{L}[\p{L}'-]*)(?: is|'s)?(?: spelled| spelt| written)(?: like| as)?(?: this)?"#, before)?[1]
    let skip: Set<String> = ["it", "that", "this", "name", "word", "which", "he", "she", "they", "is", "its"]
    let wrong = rest.first { $0.count > 2 && $0.lowercased() != right.lowercased() && alike($0, right) }
      ?? heard.flatMap { skip.contains($0.lowercased()) || $0.lowercased() == right.lowercased() ? nil : $0 }
    return Spelling(right, wrong: wrong)
  }
  private static func alike(_ a: String, _ b: String) -> Bool {
    Vault.sound(a) == Vault.sound(b) || Vault.near(a.lowercased(), b.lowercased())
  }
  /// Names start with a capital, unless the person writes them another way.
  private static func named(_ text: String) -> String {
    text.contains(where: \.isUppercase) ? text : text.prefix(1).uppercased() + text.dropFirst()
  }
}

extension Vault {
  /// Put a spelling the person gave in the Words note. An entry that was only a mishearing of it
  /// turns into it, together with everything it was known by. Nil when nothing changes.
  public static func respell(_ spelling: Spelling, in markdown: String, at date: Date) -> String? {
    let right = spelling.right
    var wrongs = [spelling.wrong].compactMap { $0 }
    var lines = [String]()
    for line in markdown.components(separatedBy: "\n") {
      if line.hasPrefix("- **"), let entry = fact(line, note: "", section: ""), entry.name.lowercased() != right.lowercased(),
        entry.name.lowercased() == spelling.wrong?.lowercased()
          || entry.name.count > 5 && sound(entry.name) == sound(right) && near(entry.name.lowercased(), right.lowercased())
      {
        wrongs += [entry.name] + entry.also
        continue
      }
      lines.append(line)
    }
    var text = lines.joined(separator: "\n")
    // The same letters with other capitals: the new ones count.
    if let old = lines.first(where: { $0.lowercased().hasPrefix("- **" + right.lowercased() + "**") }), !old.hasPrefix("- **" + right + "**") {
      text = text.replacingOccurrences(of: old, with: "- **" + right + "**" + old.dropFirst(6 + right.count))
    }
    for wrong in wrongs.isEmpty ? [right] : wrongs where wrong.lowercased() != right.lowercased() || wrongs.isEmpty {
      text = teach(right, wrong: wrong, in: text, at: date) ?? text
    }
    return text == markdown ? nil : text
  }
  /// Take a word out of the note again.
  public static func unlearn(_ name: String, in markdown: String) -> String? {
    let lines = markdown.components(separatedBy: "\n")
    let kept = lines.filter { !$0.lowercased().hasPrefix("- **" + name.lowercased() + "**") }
    return kept.count == lines.count ? nil : kept.joined(separator: "\n")
  }
}
