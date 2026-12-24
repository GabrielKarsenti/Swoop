import Foundation
import NaturalLanguage

/// How the user wants dictation written, from the Dictation note: phrases that stand for longer
/// text, and a style for each app.
public struct Manner: Sendable {
  public enum Style: String, Sendable {
    /// Capitals and full punctuation.
    case formal
    /// No period at the end.
    case casual
    /// No capitals and no period at the end.
    case lowercase
  }
  public static let file = "Dictation.md"
  public private(set) var phrases = [(said: String, text: String)]()
  public private(set) var styles = [String: Style]()
  public init() {}

  /// Reads lines such as “- **my address** · 12 Example Street” under Phrases, and
  /// “- **Messages** · casual” under Styles.
  public init(_ markdown: String) {
    var section = ""
    for line in markdown.components(separatedBy: "\n") {
      if line.hasPrefix("#") {
        section = line.drop { $0 == "#" || $0 == " " }.lowercased()
        continue
      }
      let line = line.trimmingCharacters(in: .whitespaces)
      guard line.hasPrefix("- **"), let end = line.range(of: "**", range: line.index(line.startIndex, offsetBy: 4)..<line.endIndex)
      else { continue }
      let name = line[line.index(line.startIndex, offsetBy: 4)..<end.lowerBound].trimmingCharacters(in: .whitespaces)
      var text = line[end.upperBound...].trimmingCharacters(in: .whitespaces)
      if let mark = text.first, "·:→-–".contains(mark) { text = text.dropFirst().trimmingCharacters(in: .whitespaces) }
      guard !name.isEmpty, !text.isEmpty else { continue }
      if section.hasPrefix("phrase") || section.hasPrefix("snippet") {
        guard name.count <= 60, text.count <= 4000, Self.words(name).count > 0 else { continue }
        phrases.append((name, text.replacingOccurrences(of: "\\n", with: "\n")))
      } else if section.hasPrefix("style") {
        let wish = text.lowercased()
        styles[Rules.normal(name)] =
          wish.hasPrefix("very casual") || wish.hasPrefix("lower") ? .lowercase : wish.hasPrefix("casual") ? .casual : .formal
      }
    }
    // “My home address” wins over “home address”.
    phrases.sort { $0.said.count > $1.said.count }
  }

  private static func words(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'").components(
      separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted
    ).filter { !$0.isEmpty }
  }
  /// Puts in the text a phrase stands for. Said alone, it is the whole answer, without a period.
  public func expand(_ text: String) -> String {
    let said = Self.words(text)
    if let whole = phrases.first(where: { Self.words($0.said) == said }) { return whole.text }
    var out = text
    for (phrase, long) in phrases {
      let pattern =
        #"(?i)(?<![\p{L}\p{N}_])"# + Self.words(phrase).map(NSRegularExpression.escapedPattern).joined(separator: #"[\s-]+"#)
        + #"(?![\p{L}\p{N}_])"#
      // What was put in already isn't searched again.
      out = out.components(separatedBy: "\u{1}").enumerated().map { n, part in
        n % 2 == 1
          ? part
          : part.replacingOccurrences(
            of: pattern, with: "\u{1}" + NSRegularExpression.escapedTemplate(for: long) + "\u{1}", options: .regularExpression)
      }.joined(separator: "\u{1}")
    }
    return out.replacingOccurrences(of: "\u{1}", with: "")
  }

  // MARK: Styles

  private static let chats = [
    "com.apple.mobilesms", "net.whatsapp", "ru.keepcoder.telegram", "org.telegram", "com.tdesktop", "com.tinyspeck.slackmacgap",
    "com.hnc.discord", "org.whispersystems.signal", "com.facebook.archon", "com.microsoft.teams",
  ]
  private static let mail = ["com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail", "com.superhuman"]
  private static let chatSites = ["whatsapp", "messenger", "telegram", "slack", "discord", "instagram", "google chat"]
  private static let mailSites = ["gmail", "outlook", "proton mail", "yahoo mail"]

  public static func isChat(_ bundle: String) -> Bool { chats.contains(where: bundle.lowercased().hasPrefix) }

  /// The style for an app. `title` is the window's, so sites in a browser count too.
  /// Without a setting, a short chat message ends without a period, like most people write them.
  public func style(bundle: String, name: String, title: String = "", web: Bool = false) -> Style? {
    if let own = styles[Rules.normal(name)], !web { return own }
    let title = Rules.normal(title)
    let site = web ? styles.filter { !$0.key.isEmpty && title.contains($0.key) }.max { $0.key.count < $1.key.count }?.value : nil
    if let site { return site }
    let id = bundle.lowercased()
    let chat = Self.chats.contains(where: id.hasPrefix) || (web && Self.chatSites.contains(where: title.contains))
    let mail = !chat && (Self.mail.contains(where: id.hasPrefix) || (web && Self.mailSites.contains(where: title.contains)))
    if let kind = chat ? styles["chats"] : mail ? styles["email"] : nil { return kind }
    if let own = styles[Rules.normal(name)] { return own }
    return chat ? nil : styles["everything else"] ?? .formal
  }
  /// `style` nil means the usual for a chat.
  public static func dress(_ text: String, _ style: Style?, names: [String] = []) -> String {
    guard style != .formal else { return text }
    let ends = text.filter { ".?!".contains($0) }.count
    var out = text
    if !text.contains("\n"), text.hasSuffix("."), !text.hasSuffix(".."), style != nil ? ends <= 10 : ends <= 2 { out.removeLast() }
    guard style == .lowercase else { return out }
    let known = Set(names.flatMap { $0.split(separator: " ").map { $0.lowercased() } })
    return out.components(separatedBy: "\n").map { line in
      line.components(separatedBy: " ").map { word in
        let bare = word.filter(\.isLetter)
        // Acronyms, brands and links keep their letters.
        let own = bare.dropFirst().contains(where: \.isUppercase) || word.contains("/") || word.contains("@")
          || known.contains(Dictation.plain(word))
        return own ? word : word.lowercased()
      }.joined(separator: " ")
    }.joined(separator: "\n")
  }
}

// MARK: Lists, names and the end of a dictation

extension Polish {
  /// Short bits are taken for English, since nobody can tell from three words.
  public static func isEnglish(_ text: String) -> Bool {
    guard text.split(separator: " ").count > 4 else { return true }
    let finder = NLLanguageRecognizer()
    finder.processString(text)
    guard let (language, sure) = finder.languageHypotheses(withMaximum: 1).first else { return true }
    return language == .english || sure < 0.85
  }
  private static func split(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }
  private static let numbers = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]

  /// “Bullet point milk, bullet point eggs” and “number one … number two …” become lists.
  /// Anything less clear stays a sentence.
  public static func lists(_ text: String) -> String {
    text.components(separatedBy: "\n").map(list).joined(separator: "\n")
  }
  private static func list(_ line: String) -> String {
    let all = split(line)
    guard all.count > 3 else { return line }
    func plain(_ i: Int) -> String { i < all.count ? Dictation.plain(all[i]) : "" }
    func fresh(_ i: Int) -> Bool { i == 0 || all[i - 1].last.map { ".?!:;,".contains($0) } == true }
    var starts = [(at: Int, words: Int)]()
    var bullets = false
    var i = 0
    while i < all.count {
      let bullet = plain(i) == "bullet" && ["point", "points"].contains(plain(i + 1)) || plain(i) == "bulletpoint"
      if bullet, starts.isEmpty ? fresh(i) : bullets {
        bullets = true
        starts.append((i, plain(i) == "bullet" ? 2 : 1))
        i += starts[starts.count - 1].words
        continue
      }
      if !bullets, starts.count < numbers.count {
        let next = starts.count
        let spoken = plain(i) == "number" && (plain(i + 1) == numbers[next] || plain(i + 1) == String(next + 1))
        // “1. Apples 2. Bananas”, the way the speech model sometimes writes it.
        let written = all[i] == "\(next + 1)." || all[i] == "\(next + 1))"
        // “One, … Two, …” needs its pauses, since numbers turn up in ordinary sentences.
        let paused = plain(i) == numbers[next] && fresh(i) && all[i].last.map { ",.:".contains($0) } == true
        if spoken || written || paused, !starts.isEmpty || fresh(i) {
          starts.append((i, spoken ? 2 : 1))
          i += spoken ? 2 : 1
          continue
        }
      }
      i += 1
    }
    let pausedOnly = !bullets && starts.allSatisfy { $0.words == 1 && numbers.contains(plain($0.at)) }
    guard starts.count >= (pausedOnly ? 3 : 2) else { return line }
    var out = [String]()
    let lead = all[..<starts[0].at].joined(separator: " ")
    if !lead.isEmpty { out.append(lead.hasSuffix(",") ? lead.dropLast() + ":" : lead) }
    for (n, start) in starts.enumerated() {
      let end = n + 1 < starts.count ? starts[n + 1].at : all.count
      var item = Array(all[(start.at + start.words)..<end])
      if n + 1 < starts.count { while let last = item.last, ["and", "then"].contains(Dictation.plain(last)) { item.removeLast() } }
      while let first = item.first, first.allSatisfy({ !$0.isLetter && !$0.isNumber }) { item.removeFirst() }
      guard !item.isEmpty else { return line }
      out.append((bullets ? "- " : "\(n + 1). ") + item.joined(separator: " "))
    }
    return out.joined(separator: "\n")
  }
  /// The “- ” or “2. ” in front of a list item, which cleaning must not touch.
  public static func bullet(_ line: String) -> (mark: String, text: String) {
    guard let found = line.range(of: #"^(- |\d{1,2}\. )"#, options: .regularExpression) else { return ("", line) }
    return (String(line[found]), String(line[found.upperBound...]))
  }
  /// A short list item needs no comma or period at its end.
  public static func item(_ text: String) -> String {
    var text = text
    while let last = text.last, ",;".contains(last) { text.removeLast() }
    if text.hasSuffix("."), !text.dropLast().contains(where: { ".?!".contains($0) }) { text.removeLast() }
    return text
  }

  /// “Sounds good. Press enter.” and “… Send this prompt.” end with a wish to send. In the middle
  /// of a sentence the words are just words.
  public static func enter(_ text: String) -> (text: String, press: Bool) {
    var rest = text
    var press = false
    // “Send this prompt. Now send the prompt.” says it twice.
    while let shorter = parting(rest, again: press) { (rest, press) = (shorter, true) }
    return (rest, press)
  }
  private static let explains: Set<String> = [
    "when", "once", "after", "if", "to", "then", "type", "click", "select", "choose", "first", "next", "now", "just",
    "open", "go", "log", "sign", "finally", "don", "dont", "do", "pick", "fill", "write", "paste", "copy", "enter", "add",
    "scroll", "before", "until", "and", "or",
  ]
  /// Things “send it” could be about, other than the words being dictated.
  private static let parcels: Set<String> = [
    "email", "emails", "mail", "message", "messages", "reply", "letter", "invite", "invitation", "invoice", "file", "files", "report",
    "text", "note", "link", "photo", "picture", "document", "form", "draft", "application", "package", "money", "order", "prompt", "prompts",
  ]
  /// The text without a wish to send at its end, or nil when there is none.
  private static func parting(_ text: String, again: Bool) -> String? {
    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let open = String(body.reversed().drop { ".!?… ".contains($0) }.reversed())
    func after(_ marks: String) -> (rest: String, wish: String) {
      let cut = open.lastIndex { marks.contains($0) }.map { open.index(after: $0) } ?? open.startIndex
      return (String(open[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines), Rules.normal(String(open[cut...])))
    }
    func wishes(_ wish: String, after rest: String) -> Bool {
      func matches(_ shape: String) -> Bool { wish.range(of: shape, options: .regularExpression) != nil }
      if matches("^(?:press|hit) (?:enter|return|send)$") || matches(Dictation.sendsPrompt) { return true }
      // “Now send a prompt” is “now send the prompt”. “Then send a prompt” explains something.
      if matches("^(?:(?:ok|okay|and|now|please) )*send a prompt(?: now)?$") { return again || wish.contains("now") || wish.hasPrefix("ok") }
      guard matches("^(?:(?:ok|okay|now|please|yes|alright|go ahead and) )*send (?:it|this|that|(?:this|the) message)(?: now| off| please)*$") else { return false }
      // “Write an email to Sam. Send it.” is about the email.
      let last = rest.split(whereSeparator: { ".!?…\n".contains($0) }).suffix(2).joined(separator: " ")
      return again || !Rules.normal(last).split(separator: " ").contains { parcels.contains(String($0)) }
    }
    let sentence = after(".!?…\n")
    if wishes(sentence.wish, after: sentence.rest) { return sentence.rest }
    // Speech often comes out with a comma there: “That sounds good to me, press enter.” But “When
    // you're done, press enter” and “Type your name, press enter” explain something.
    let clause = after(".!?…\n,")
    if clause.rest.hasSuffix(","), wishes(clause.wish, after: clause.rest) {
      let last = clause.rest.dropLast().split(whereSeparator: { ".!?…\n".contains($0) }).last ?? ""
      let words = Rules.normal(String(last)).split(separator: " ").map(String.init)
      if words.count > 2, !explains.contains(words[0]) { return clause.rest.dropLast() + "." }
    }
    // “… as compact as possible and send this prompt.”
    if let joined = open.range(of: #"(?i),? and (?:then )?send (?:this|us) prompt(?: now)?$"#, options: .regularExpression) {
      return open[..<joined.lowerBound] + "."
    }
    return nil
  }

  /// Names in the text on screen: words with a capital that aren't ordinary words.
  public static func names(in texts: [String], limit: Int = 150, isWord: (String) -> Bool) -> [String] {
    var seen = Set<String>()
    var found = [String]()
    for text in texts {
      for raw in text.components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'’-")).inverted) {
        var word = raw.trimmingCharacters(in: CharacterSet(charactersIn: "'’-"))
        if word.hasSuffix("'s") || word.hasSuffix("’s") { word = String(word.dropLast(2)) }
        guard (4...30).contains(word.count), word.first?.isUppercase == true, word.contains(where: \.isLowercase),
          seen.insert(word).inserted, seen.count < 600, !isWord(word.lowercased())
        else { continue }
        found.append(word)
        if found.count == limit { return found }
      }
    }
    return found
  }
  /// A name that sounds the same as one on screen gets the spelling on screen.
  public static func nearby(_ text: String, names: [String], isWord: (String) -> Bool) -> String {
    guard !names.isEmpty else { return text }
    let shown = Set(names.map { $0.lowercased() })
    return text.components(separatedBy: "\n").map { line in
      var start = true
      return line.components(separatedBy: " ").map { word in
        let head = word.prefix { !$0.isLetter }
        var tail = String(word.dropFirst(head.count).reversed().prefix { !$0.isLetter }.reversed())
        var core = String(word.dropFirst(head.count).dropLast(tail.count))
        let first = start
        start = tail.contains { ".?!:".contains($0) }
        for end in ["'s", "’s"] where core.hasSuffix(end) {
          core = String(core.dropLast(2))
          tail = end + tail
        }
        guard core.count > 3, core.allSatisfy({ $0.isLetter || "'’-".contains($0) }), !shown.contains(core.lowercased()) else { return word }
        // An ordinary word stays, unless it was written as a name in the middle of a sentence.
        guard !isWord(core.lowercased()) || (!first && core.first?.isUppercase == true) else { return word }
        let same = names.filter { name in
          name.first?.lowercased() == core.first?.lowercased() || Vault.sound(name).first == Vault.sound(core).first
        }.filter { Vault.sound($0) == Vault.sound(core) && Vault.near($0.lowercased(), core.lowercased()) }
        return same.count == 1 ? head + same[0] + tail : word
      }.joined(separator: " ")
    }.joined(separator: "\n")
  }

  /// The user changed a dictated name to spell it their way. Returns what was typed and what it
  /// should have been. Changing what they said isn't a spelling, so ordinary words don't count.
  public static func fixed(_ typed: String, in now: String, isWord: (String) -> Bool) -> (wrong: String, right: String)? {
    func trim(_ word: String) -> String { word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted) }
    let old = split(typed)
    let new = split(now)
    guard old.count > 1, old.count < 300, new.count < 4000, !new.isEmpty else { return nil }
    var best: (wrong: String, right: String)?
    for start in new.indices {
      var same = 0
      while same < old.count, start + same < new.count, old[same] == new[start + same] { same += 1 }
      if same == old.count { return nil }
      guard best == nil, same > 0 || start == 0 || new.count - start >= old.count - 2 else { continue }
      for gone in 1...3 where same + gone <= old.count {
        for put in 1...3 where start + same + put <= new.count {
          let rest = old[(same + gone)...]
          let left = new[(start + same + put)...]
          guard rest.count <= left.count, zip(rest, left).allSatisfy({ $0 == $1 }), same + rest.count >= max(1, old.count / 2 - 1)
          else { continue }
          let wrong = trim(old[same..<(same + gone)].joined(separator: " "))
          let right = trim(new[(start + same)..<(start + same + put)].joined(separator: " "))
          if best == nil, isSpelling(wrong, right, isWord) { best = (wrong, right) }
        }
      }
    }
    return best
  }
  private static func isSpelling(_ wrong: String, _ right: String, _ isWord: (String) -> Bool) -> Bool {
    func squeeze(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
    let a = squeeze(wrong)
    let b = squeeze(right)
    guard wrong != right, (3...40).contains(right.count), (3...40).contains(wrong.count), b.count > 2,
      right.first?.isLetter == true, !right.contains(where: { "@/\\*·".contains($0) }), right.filter(\.isNumber).count < 3,
      !ActionPolicy.sensitive(right), ActionPolicy.clean(right)
    else { return false }
    let parts = split(right)
    // A name has a capital, and is written in its own way or isn't an ordinary word.
    guard parts.allSatisfy({ $0.first?.isUppercase == true || $0.dropFirst().contains(where: \.isUppercase) }),
      parts.contains(where: { $0.dropFirst().contains(where: \.isUppercase) || !isWord($0.lowercased()) })
    else { return false }
    return a == b || Vault.sound(a) == Vault.sound(b) || Vault.near(a, b)
  }
}

extension Vault {
  /// Adds a spelling to the Words note, next to the name if it is there already. Nil when the
  /// note already says so.
  public static func teach(_ right: String, wrong: String, in markdown: String, at date: Date) -> String? {
    guard !right.contains("*"), !right.contains("\n"), !wrong.contains(","), !wrong.contains("·"), !wrong.contains("\n") else { return nil }
    let wrong = wrong.lowercased()
    let same = Rules.normal(wrong) == Rules.normal(right)
    var lines = markdown.components(separatedBy: "\n")
    for n in lines.indices where lines[n].lowercased().hasPrefix("- **" + right.lowercased() + "**") {
      guard !same, let fact = fact(lines[n], note: "", section: ""), !fact.also.contains(where: { $0.lowercased() == wrong }) else { return nil }
      if let also = lines[n].range(of: "also: ") {
        lines[n].insert(contentsOf: wrong + ", ", at: also.upperBound)
      } else {
        lines[n] += " · also: " + wrong
      }
      return lines.joined(separator: "\n")
    }
    let day = DateFormatter()
    day.locale = Locale(identifier: "en_US_POSIX")
    day.dateFormat = "yyyy-MM-dd"
    while lines.last?.isEmpty == true { lines.removeLast() }
    lines.append("- **" + right + "**" + (same ? "" : " · also: " + wrong) + " · seen " + day.string(from: date))
    return lines.joined(separator: "\n") + "\n"
  }
}
