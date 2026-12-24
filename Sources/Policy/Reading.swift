import Foundation

/// Turns repeated readings of the same growing audio into steady text. A word counts once two
/// readings in a row agree on it. Holds words only, never audio.
public struct Reading: Sendable {
  private var kept = [String]()
  private var last = [String]()
  private var steady = 0
  private var changed = 0.0
  public init() {}

  public static func words(_ text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).map(String.init)
  }
  private static func shared(_ a: [String], _ b: [String]) -> Int {
    zip(a, b).prefix { Dictation.plain($0) == Dictation.plain($1) }.count
  }

  /// Everything settled so far, plus the newest word, which may still change.
  public mutating func read(_ text: String, at seconds: Double) -> String {
    let now = Self.words(text)
    let same = Self.shared(last, now)
    if same != now.count || same != last.count { changed = seconds }
    steady = same
    last = now
    return (kept + now.prefix(min(steady + 1, now.count))).joined(separator: " ")
  }
  public var all: String { (kept + last).joined(separator: " ") }
  public var isEmpty: Bool { kept.isEmpty && last.isEmpty }

  private static let open: Set<String> = [
    "and", "then", "to", "the", "a", "an", "that", "says", "in", "into", "my", "with", "for", "of",
    "or", "but", "so", "um", "uh", "because", "if", "when", "like", "saying", "on", "at", "from",
  ]
  /// Nothing new for a moment. A finished sentence ends sooner than one that trails off.
  /// `quick` means the words so far are a whole command, such as “open Messages”.
  public func ended(at seconds: Double, quick: Bool = false) -> Bool {
    guard let word = last.last ?? kept.last else { return false }
    let wait =
      Self.open.contains(Dictation.plain(word))
      ? 1.5 : quick ? 0.4 : ".?!".contains(word.last ?? " ") ? 0.65 : 0.8
    return seconds - changed >= wait
  }
  /// The first words left the audio being read, so keep them as they are.
  public mutating func keep(_ count: Int) {
    let count = min(count, last.count)
    kept += last.prefix(count)
    last.removeFirst(count)
    steady = max(0, steady - count)
  }
  public mutating func clear() { self = Reading() }
}
