import Foundation

/// The sentences that ask for a “go on”. They stand in reports, in news and under answers. One that is settled goes out of
/// all of them, wherever it was settled, and the next one takes its place.
public struct Asks: Equatable, Sendable {
  /// The requests in line, while they wait for a word.
  public let line: [String]
  /// What was interrupted and waits for one.
  public let before: Unfinished?
  public init(line: [String] = [], before: Unfinished? = nil) { (self.line, self.before) = (line, before) }

  private static let next = "Say “go on” for the next: "
  /// What is in line because it came too late ends its news with this.
  private static let now = "Say “go on” to do it now."
  private static let after = " is still open, too, and comes after it."
  /// The answers to “after that, …”.
  private static let promises = ["I’ll do that next: ", "It’s in line behind "]

  /// A request the way a report names it.
  public static func name(_ words: String, _ most: Int = 70) -> String { "“" + short(words, most) + "”" }
  private static func short(_ words: String, _ most: Int) -> String {
    let line = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard line.count > most else { return line }
    let start = line.prefix(most)
    return start[..<(start.lastIndex(of: " ") ?? start.endIndex)] + "…"
  }
  /// The news about a request whose time has passed.
  public static func late(_ words: String, for time: String) -> String { "I didn’t do this, because it was for " + time + ": " + end(words) }
  private static func end(_ words: String) -> String { name(words, 200) + ". " + now }
  /// The news that one more is open, behind the one that was just told.
  public static func after(_ words: String) -> String { name(words) + after }

  /// The news that it is in line, with this many before it.
  public static func comes(_ words: String, behind others: Int) -> String {
    (others == 0 ? promises[0] : promises[1] + "\(others) more: ") + short(words, 200)
  }

  /// Asks for the next one in line.
  public var next: String? { line.first.map { Self.next + Self.short($0, 120) } }

  /// What still counts of a text. With `about` only that question stands in it, since a “go on” is for that one. What else
  /// is open is told there, and asks once that is settled.
  public func current(_ text: String, about: Questions.About? = nil) -> String {
    guard text.contains("“go on”") || text.contains(Self.after) || Self.promises.contains(where: text.contains) else { return text }
    func asks(_ one: Questions.About) -> Bool { about == nil || about == one }
    // The news about one that came too late asks for it already.
    let next = !asks(.next) || line.first.map { text.contains(Self.end($0)) } == true ? nil : next
    return text.components(separatedBy: "\n\n").compactMap { part -> String? in
      func without(_ question: String) -> String { part.dropLast(question.count).trimmingCharacters(in: .whitespaces) }
      // The line waits for a word now, so nothing in it comes by itself.
      if !line.isEmpty, Self.promises.contains(where: part.hasPrefix) { return nil }
      if let ask = part.range(of: Self.next, options: .backwards) {
        let rest = part[ask.upperBound...], end = rest.firstIndex(where: \.isNewline) ?? rest.endIndex
        let left = part[..<ask.lowerBound] + (next ?? "") + part[end...]
        return left.trimmingCharacters(in: .whitespaces)
      }
      if part.hasSuffix(Self.now) { return !line.contains { part.hasSuffix(Self.end($0)) } ? nil : asks(.next) ? part : without(Self.now) }
      if part.hasSuffix(Self.after) { return before != nil && line.contains { part == Self.after($0) } ? part : nil }
      guard let story = Unfinished.story(in: part) else { return part }
      return story != before?.story ?? "" ? without(story) : asks(.before) ? part : without(Unfinished.ask)
    }.filter { !$0.isEmpty }.joined(separator: "\n\n")
  }
  /// The text without any question, as it stands in the history and is copied or read aloud.
  public static func report(_ text: String) -> String { Asks().current(text) }

  /// What a text asks. The last question in it is the newest.
  public func questions(in text: String) -> [Questions.About] {
    func place(_ words: String?) -> String.Index? { words.flatMap { text.range(of: $0, options: .backwards)?.lowerBound } }
    let nexts = ([next] + line.map(Self.end)).compactMap(place).max()
    let all: [(about: Questions.About, place: String.Index?)] = [(.before, place(before?.story)), (.next, nexts)]
    return all.filter { $0.place != nil }.sorted { $0.place! < $1.place! }.map(\.about)
  }
  /// The text with this question in it, unless it asks that already. `isReading` is for an answer or news.
  public func adding(_ about: Questions.About, to text: String, isReading: Bool = false) -> String {
    guard let ask = about == .next ? next : about == .before ? before?.story : nil, !questions(in: text).contains(about) else { return text }
    guard let last = text.last else { return ask }
    // A report goes on in the same line, and something to read stays apart from it.
    guard !isReading, !text.contains(where: \.isNewline) else { return text + "\n\n" + ask }
    return text + (".!?…".contains(last) ? " " : ". ") + ask
  }
}
