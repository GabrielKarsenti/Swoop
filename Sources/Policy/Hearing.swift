import Foundation

/// Two models heard the same sound. The careful one is right more often, with these exceptions.
public enum Hearing {
  private static func words(_ text: String) -> [String] { text.split(whereSeparator: \.isWhitespace).map(String.init) }

  /// `voice` is for how many seconds somebody talked since the sentence before this one, which the careful model
  /// read together with it. Nil when there was none before.
  public static func choose(
    quick: String, careful: String?, names: [String] = [], voice: Double? = nil, isWord: (String) -> Bool = { _ in true }
  ) -> String {
    guard let careful = careful?.trimmingCharacters(in: .whitespacesAndNewlines) else { return quick }
    let (few, many) = (words(quick), words(careful))
    // Read on its own, a breath after a sentence sounds like “yeah” or “ha ha ha”. Next to the sentence it is only
    // a breath. Nobody says seven words in a second, so more than that is made up too.
    if many.isEmpty {
      guard let voice else { return quick }
      return few.count > 3 && Double(few.count) <= voice * 7 ? quick : ""
    }
    // Out of a cough or a click it can make a “yes”. Both have to hear a short answer.
    if few.isEmpty { return many.count > 3 ? careful : "" }
    // It lost its place, or went round in circles.
    guard many.count * 2 + 3 >= few.count, !circles(many) || circles(few) else { return quick }
    return lend(from: few, to: many, names: names, isWord: isWord)
  }
  /// The same few words again and again.
  static func circles(_ words: [String]) -> Bool {
    let plain = words.map(Dictation.plain)
    for size in 1...6 where plain.count >= size * 5 {
      var run = 0
      for i in size..<plain.count {
        run = plain[i] == plain[i - size] ? run + 1 : 0
        if run >= size * 4 { return true }
      }
    }
    return false
  }
  /// The quick model knows the names in the dictionary and listens for them. Where it heard one and the other
  /// model wrote something that sounds like it, it is the name.
  static func lend(from quick: [String], to careful: [String], names: [String], isWord: (String) -> Bool) -> String {
    let known = Dictionary(names.map { (squeeze($0), $0) }, uniquingKeysWith: { a, _ in a })
    guard !known.isEmpty else { return careful.joined(separator: " ") }
    var out = careful
    for part in differences(quick.map(squeeze), careful.map(squeeze)).reversed() {
      let (heard, wrote) = (Array(quick[part.a]), Array(careful[part.b]))
      guard !wrote.isEmpty, wrote.count <= 3, heard.count <= 3, let name = known[squeeze(heard.joined())],
        known[squeeze(wrote.joined())] == nil, sounds(name, like: wrote.joined())
      else { continue }
      // An ordinary word stays when the name is an ordinary word too: “canvas” and “canvass”.
      if isWord(name.lowercased()), wrote.allSatisfy({ isWord($0.lowercased().filter(\.isLetter)) }), name.dropFirst().allSatisfy(\.isLowercase),
        Vault.sound(name) != Vault.sound(wrote.joined())
      { continue }
      let end = String(wrote.last!.reversed().prefix { ",.?!;:".contains($0) }.reversed())
      out.replaceSubrange(part.b, with: [name + end])
    }
    return out.joined(separator: " ")
  }
  private static func squeeze(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
  private static func sounds(_ name: String, like other: String) -> Bool {
    let (a, b) = (Array(Vault.sound(name)), Array(Vault.sound(other)))
    guard !a.isEmpty, !b.isEmpty else { return false }
    return distance(a, b) * 5 <= max(a.count, b.count) * 2
  }
  private static func distance(_ a: [Character], _ b: [Character]) -> Int {
    var row = Array(0...b.count)
    for i in 1...a.count {
      var last = row[0]
      row[0] = i
      for j in 1...b.count { (last, row[j]) = (row[j], min(row[j] + 1, row[j - 1] + 1, last + (a[i - 1] == b[j - 1] ? 0 : 1))) }
    }
    return row[b.count]
  }
  /// The stretches where two lists differ, between words that are the same in both.
  private static func differences(_ a: [String], _ b: [String]) -> [(a: Range<Int>, b: Range<Int>)] {
    guard a.count < 1500, b.count < 1500 else { return [] }
    var same = [[Int]](repeating: [Int](repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in stride(from: a.count - 1, through: 0, by: -1) {
      for j in stride(from: b.count - 1, through: 0, by: -1) {
        same[i][j] = a[i] == b[j] ? same[i + 1][j + 1] + 1 : max(same[i + 1][j], same[i][j + 1])
      }
    }
    var found = [(a: Range<Int>, b: Range<Int>)]()
    var (i, j, x, y) = (0, 0, 0, 0)
    func note() { if x < i || y < j { found.append((x..<i, y..<j)) } }
    while i < a.count, j < b.count {
      if a[i] == b[j] {
        note()
        (i, j) = (i + 1, j + 1)
        (x, y) = (i, j)
      } else if same[i + 1][j] >= same[i][j + 1] { i += 1 } else { j += 1 }
    }
    (i, j) = (a.count, b.count)
    note()
    return found
  }
}
