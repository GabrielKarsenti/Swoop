import Foundation

/// “New line”, “two shift enters”, “press shift enter twice”: orders to break the line, said in the
/// middle of the words to type. Talking about a line, as in “a new line of shoes”, stays text.
enum Breaks {
  struct Found: Equatable {
    /// Words said before the name of the break that belong to the order: “then do like two”.
    var before: Int
    /// The words of the break itself, with “twice” or “please” after it.
    var length: Int
    var lines: Int
  }
  private static let numbers = [
    "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "2": 2, "3": 3, "4": 4, "5": 5, "6": 6, "couple": 2, "double": 2,
  ]
  private static let verbs: Set<String> = ["do", "add", "put", "make", "press", "hit", "give", "insert", "start", "type", "use", "leave"]
  private static let links: Set<String> = ["like", "me", "in", "a", "of", "just", "another", "one", "the"]
  private static let leads: Set<String> = ["and", "then", "please", "just", "now", "okay", "ok", "so", "um", "uh", "like", "also"]
  private static let articles: Set<String> = [
    "a", "an", "the", "this", "that", "each", "every", "another", "one", "any", "no", "whole", "with", "using", "your", "my", "of",
  ]
  /// Someone doing it, or a reason to: “when I press shift enter”, “to add a new line”.
  private static let tellers: Set<String> = [
    "i", "you", "we", "they", "it", "to", "can", "could", "will", "should", "would", "don't", "not", "never", "didn't", "doesn't",
    "when", "if", "that", "and i", "who", "users", "people", "must", "might", "may", "let's",
  ]
  /// What comes after a break that is only being talked about.
  private static let topics: Set<String> = [
    "of", "key", "keys", "shortcut", "shortcuts", "button", "buttons", "command", "commands", "character", "characters", "item", "items",
    "feature", "features", "option", "thing", "is", "isn't", "are", "aren't", "was", "wasn't", "does", "doesn't", "should", "shouldn't",
    "works", "work", "didn't", "to", "for", "between", "instead", "that", "in",
  ]

  /// The name of a break at `i`: how many words it takes and how many lines it is worth.
  private static func name(_ plain: [String], at i: Int) -> (length: Int, lines: Int, key: Bool, many: Bool)? {
    let word = plain[i]
    let next = i + 1 < plain.count ? plain[i + 1] : ""
    switch (word, next) {
    case ("new", "line"), ("line", "break"): return (2, 1, false, false)
    case ("new", "lines"), ("line", "breaks"): return (2, 1, false, true)
    case ("new", "paragraph"): return (2, 2, false, false)
    case ("new", "paragraphs"): return (2, 2, false, true)
    case ("shift", "enter"), ("shift", "return"): return (2, 1, true, false)
    case ("shift", "enters"), ("shift", "returns"): return (2, 1, true, true)
    case ("newline", _), ("linebreak", _): return (1, 1, false, false)
    case ("newlines", _), ("linebreaks", _): return (1, 1, false, true)
    // “Shift-Enter” loses its hyphen.
    case ("shiftenter", _), ("shiftreturn", _): return (1, 1, true, false)
    case ("shiftenters", _), ("shiftreturns", _): return (1, 1, true, true)
    default: return nil
    }
  }
  private static func ends(_ word: String) -> Bool { word.last.map { ".?!,;:".contains($0) } ?? false }
  private static func stops(_ word: String) -> Bool { word.last.map { ".?!".contains($0) } ?? false }

  /// `floor` is where the words that are already dealt with end.
  static func find(_ raw: [String], _ plain: [String], at i: Int, floor: Int) -> Found? {
    guard let name = name(plain, at: i) else { return nil }
    var end = i + name.length
    var lines = name.lines
    // “Shift enter twice”, “shift enter two times”.
    if !ends(raw[end - 1]), end < plain.count {
      if plain[end] == "twice" { (end, lines) = (end + 1, lines * 2) }
      else if end + 1 < plain.count, plain[end + 1] == "times", let n = numbers[plain[end]] { (end, lines) = (end + 2, lines * n) }
    }
    // “… here.” and “… please.” close the order.
    if !ends(raw[end - 1]), end < plain.count, ["here", "please", "now"].contains(plain[end]), end + 1 == plain.count || ends(raw[end]) { end += 1 }
    let next = end < plain.count && !ends(raw[end - 1]) ? plain[end] : ""

    // Walk back over “two”, “like two”, “a couple of” and the verb, inside this sentence.
    var start = i
    var count: Int?
    var verb = false
    var linked = i
    while linked > floor, !ends(raw[linked - 1]) {
      let word = plain[linked - 1]
      if count == nil, let n = numbers[word] {
        count = n
        linked -= 1
        start = linked
      } else if verbs.contains(word) {
        verb = true
        linked -= 1
        start = linked
        break
      } else if links.contains(word) {
        linked -= 1
      } else {
        break
      }
    }
    if verb {
      while start > floor, !ends(raw[start - 1]), leads.contains(plain[start - 1]) { start -= 1 }
      // “Then write two, like, do like two shift enters”: the first try goes too.
      var back = start
      var again = false
      while back > floor, !ends(raw[back - 1]) {
        let word = plain[back - 1]
        guard word == "write" || verbs.contains(word) || numbers[word] != nil || again && leads.contains(word) else { break }
        back -= 1
        if word == "write" || verbs.contains(word) { again = true }
        if again { start = back }
      }
    }
    let opens = start == 0 || start == floor || ends(raw[start - 1])
    let before = start > floor ? plain[start - 1] : ""
    if topics.contains(next) { return nil }
    if verb, tellers.contains(before) { return nil }
    let found = Found(before: i - start, length: end - i, lines: lines * (count ?? 1))
    if verb {
      // “Do like two shift enters” is an order anywhere. “Start a new line here” only on its own.
      if name.key || opens && (next.isEmpty || next == "and" || next == "then" || count != nil) { return found }
      return nil
    }
    if let _ = count {
      return name.key || opens && next.isEmpty ? found : nil
    }
    let named = i > floor && !ends(raw[i - 1]) && (articles.contains(plain[i - 1]) || name.key && tellers.contains(plain[i - 1]))
    return named || name.many && !opens ? nil : found
  }
}
