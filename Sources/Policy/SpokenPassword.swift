import Foundation

/// A password said out loud, one character or word at a time.
///
/// Letters are small unless the person says “capital”, because the recognizer puts capitals where it
/// likes: “t u l i p four two” arrives as “TULIP42”.
public enum SpokenPassword {
  // MARK: Asking for it

  private static let polite = #"(?:(?:hey |ok |okay )?swoop )?(?:please |can you |could you |i want to |i need to |let me |let s |now )*"#
  private static let which = #"(?:my|the|a|this|that)(?: \S+)?(?: \S+)? password"#
  /// Words that may be the start of a password. Nothing after them is shown or kept, even before the
  /// sentence is over.
  public static func mayOpen(_ text: String) -> Bool {
    let text = Rules.normal(text)
    // “Type my saved password” is about one in Swoop's settings, so there is nothing to say out loud.
    guard text.range(of: #"\b(?:type|enter|fill|put|use)\b.*\b(?:saved|stored)\b.*\bpassword\b"#, options: .regularExpression) == nil else { return false }
    return ["(?:my|the) password(?: (?:for|on|to|at) (?:\\S+ ){1,3}?)? ?(?:is|s)\\b", "(?:type|enter|fill|put|input|say|spell)(?: in| out)? " + which + "\\b"].contains {
      text.range(of: "^" + polite + $0, options: .regularExpression) != nil
    }
  }
  private static let complaints: Set<String> = [
    "wrong", "not", "incorrect", "expired", "missing", "too", "gone", "on", "in", "saved", "already", "right", "correct there",
  ]
  /// “My password is …” and “type my password”, with what was said after it. Nil for anything else.
  public static func opens(_ text: String) -> String? {
    guard mayOpen(text) else { return nil }
    if let found = text.firstMatch(of: #/(?i)\bpassword(?:\s+(?:for|on|to|at)(?:\s+\S+){1,3}?)?(?:\s*['’]s|\s+is)\b[:,]?\s*/#) {
      let rest = String(text[found.range.upperBound...])
      let first = Rules.normal(rest).split(separator: " ").first.map(String.init) ?? ""
      return complaints.contains(first) ? nil : rest
    }
    // “Type my password” needs nothing after it. What does come is the name of the site.
    return ""
  }

  /// “Type tulip in the password box”, when there is nothing else to do after it.
  public static func fills(_ text: String) -> String? {
    Access.fill(text).flatMap { $0.rest.isEmpty ? $0.words : nil }
  }

  // MARK: Saying it

  private static let type: Set<String> = [
    "type it", "type it in", "type that", "type that in", "enter it", "fill it in", "put it in", "done", "i m done", "that s it", "that is it",
    "that s all",
  ]
  private static let clear: Set<String> = ["start over", "clear", "clear it", "clear that", "clear everything", "erase everything", "delete everything", "try again"]
  private static let undo: Set<String> = ["delete that", "scratch that", "undo", "undo that", "take that back", "erase that"]
  private static let erase: Set<String> = ["backspace", "delete the last letter", "delete the last one", "delete the last character", "erase the last letter"]

  /// What to do with one sentence.
  public static func read(_ text: String) -> [PasswordEdit] {
    var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    func plain(_ words: some Collection<String>) -> String { Rules.normal(words.joined(separator: " ")) }
    let whole = plain(words)
    guard !whole.isEmpty else { return marks(words) }
    if Rules.isStop(text) || ["forget it", "close it", "close"].contains(whole) { return [.cancel] }
    if type.contains(whole) { return [.type] }
    if clear.contains(whole) { return [.clear] }
    if undo.contains(whole) { return [.undo] }
    if erase.contains(whole) { return [.erase] }
    var ends = false
    // “Tulip 42, type it.”
    for ending in ["then type it in", "and type it in", "then type it", "and type it", "type it in", "type it", "enter it", "fill it in"] {
      let count = ending.split(separator: " ").count
      guard words.count > count, plain(words.suffix(count)) == ending else { continue }
      words.removeLast(count)
      ends = true
      break
    }
    if let rest = opens(words.joined(separator: " ")) { words = rest.split(whereSeparator: \.isWhitespace).map(String.init) }
    if words.count > 1, ["it s", "it is"].contains(plain(words.prefix(1))) { words.removeFirst() }
    if words.count > 2, plain(words.prefix(2)) == "it is" { words.removeFirst(2) }
    let piece = characters(words)
    return (piece.isEmpty ? [] : [.add(piece)]) + (ends ? [.type] : [])
  }
  /// The recognizer wrote the symbols itself, such as “!?”.
  private static func marks(_ words: [String]) -> [PasswordEdit] {
    let piece = words.joined().filter { !",.".contains($0) }
    return piece.isEmpty ? [] : [.add(piece)]
  }

  /// Longest names first, so “open bracket” isn’t read as a word and a bracket.
  private static let names: [(said: String, mark: String)] = [
    ("exclamation point|exclamation mark|bang", "!"), ("question mark", "?"), ("at sign|at sine|at symbol", "@"),
    ("hashtag|hash tag|hash|pound sign|number sign", "#"), ("dollar sign|dollar", "$"), ("percent sign|percent", "%"),
    ("ampersand|and sign", "&"), ("asterisk|star", "*"), ("plus sign|plus", "+"), ("equals sign|equal sign|equals", "="),
    ("dash|hyphen|minus sign|minus", "-"), ("underscore|under score", "_"), ("dot|period|full stop", "."), ("comma", ","),
    ("semicolon|semi colon", ";"), ("colon", ":"), ("backslash|back slash", "\\"), ("forward slash|slash", "/"),
    ("vertical bar|pipe", "|"), ("tilde", "~"), ("caret|carrot", "^"), ("back tick|backtick", "`"),
    ("open parenthesis|open paren|left parenthesis|left paren", "("), ("close parenthesis|close paren|right parenthesis|right paren", ")"),
    ("open bracket|left bracket", "["), ("close bracket|right bracket", "]"), ("open brace|left brace|open curly bracket", "{"),
    ("close brace|right brace|close curly bracket", "}"), ("less than sign|less than", "<"), ("greater than sign|greater than", ">"),
    ("apostrophe|single quote", "'"), ("double quote|quotation mark|quote", "\""), ("space bar|space", " "),
  ]
  private static let symbols: [([String], String)] = {
    var all = [([String], String)]()
    for name in names {
      for said in name.said.split(separator: "|") { all.append((said.split(separator: " ").map(String.init), name.mark)) }
    }
    return all.sorted { $0.0.count > $1.0.count }
  }()
  private static let digits: [String: Int] = [
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11,
    "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
  ]
  private static let tens: [String: Int] = [
    "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
  ]

  private enum Size { case small, first, all }
  private static let sizes: [([String], Size)] = [
    (["all", "caps"], Size.all), (["all", "capitals"], .all), (["upper", "case"], .first), (["uppercase"], .first), (["capital"], .first),
    (["cap"], .first), (["lower", "case"], .small), (["lowercase"], .small),
  ]
  static func characters(_ said: [String]) -> String {
    // What the recognizer adds to make it a sentence isn't part of it. “!” it only writes when it is said.
    let words = said.map(bare).filter { !$0.isEmpty }
    let plain = words.map { Rules.normal($0) }
    func says(_ names: [String], at n: Int) -> Bool { n + names.count <= plain.count && Array(plain[n..<n + names.count]) == names }
    var result = ""
    var size = Size.small
    var n = 0
    while n < words.count {
      if ["um", "uh", "uhm", "hmm"].contains(plain[n]) {
        n += 1
        continue
      }
      // “The word star” is a word, not a symbol.
      if let count = [["the", "word"], ["word"]].first(where: { says($0, at: n) })?.count, n + count < words.count {
        result += sized(words[n + count], size)
        (size, n) = (.small, n + count + 1)
        continue
      }
      if let (names, new) = sizes.first(where: { says($0.0, at: n) }), n + names.count < words.count {
        (size, n) = (new, n + names.count)
        // “Capital letter T”
        if says(["letter"], at: n), n + 1 < words.count { n += 1 }
        continue
      }
      // “B as in boy”
      if words[n].count == 1, says(["as", "in"], at: n + 1), n + 3 < words.count {
        result += sized(words[n], size)
        (size, n) = (.small, n + 4)
        continue
      }
      if size == .small, let (names, mark) = symbols.first(where: { says($0.0, at: n) }) {
        result += mark
        n += names.count
        continue
      }
      if let ten = tens[plain[n]] {
        let one = n + 1 < plain.count ? digits[plain[n + 1]].flatMap { (1...9).contains($0) ? $0 : nil } : nil
        result += String(ten + (one ?? 0))
        n += one == nil ? 1 : 2
        continue
      }
      if let digit = digits[plain[n]] {
        result += String(digit)
        n += 1
        continue
      }
      result += sized(words[n], size)
      (size, n) = (.small, n + 1)
    }
    return result
  }
  private static func bare(_ word: String) -> String {
    var word = word.replacing("’", with: "'")
    while let last = word.last, ",.?;:…”\"".contains(last) { word.removeLast() }
    while let first = word.first, "“\"".contains(first) { word.removeFirst() }
    // Letters said one by one can come as “H-U-N-T-E”.
    if word.wholeMatch(of: #/(?:[A-Za-z]-)+[A-Za-z0-9]/#) != nil { word = word.replacing("-", with: "") }
    return word
  }
  private static func sized(_ word: String, _ size: Size) -> String {
    switch size {
    case .small: word.lowercased()
    case .first: word.prefix(1).uppercased() + word.dropFirst().lowercased()
    case .all: word.uppercased()
    }
  }
}
