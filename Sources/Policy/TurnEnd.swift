import Foundation

/// Guesses on a call whether the person is done, or only thinking. It never goes by silence alone: what the
/// words sound like decides how long a silence has to be. Waiting a little too long is better than cutting
/// them off, so only what is clearly complete goes out soon.
///
/// The numbers come from how one person really pauses: most pauses inside a sentence are over in a second,
/// but after “um” or in the middle of a thought they often last three to six.
public struct TurnEnd: Sendable {
  public enum Shape: Equatable, Sendable {
    /// “Stop”, or “yes” to a question: nobody goes on after that.
    case order
    /// A whole command that Swoop knows.
    case command
    case question
    case sentence
    /// Neither finished nor clearly open.
    case loose
    /// It breaks off: “um”, “and then”, “send it to”.
    case open
  }
  /// The longest pause of this turn that they went on after. Who thinks slowly now does so again.
  private var longest = 0.0
  private var began: Double?
  private var words = [String]()
  private var changed = 0.0
  private var voiced = 0.0
  public init() {}

  public static let most = 9.0

  /// What was said so far, at this second of the call. `voice` means somebody is talking right now.
  /// True once they are done.
  public mutating func hear(_ text: String, voice: Bool, at now: Double, command: Bool = false, answers: Bool = false) -> Bool {
    let new = Self.plain(text)
    if voice {
      // The sound says it before the words do.
      if !words.isEmpty { longest = max(longest, now - max(changed, voiced)) }
      voiced = now
    }
    if new != words {
      // The last word can still turn into another one. That isn't talking.
      if new.count > words.count, !words.isEmpty { longest = max(longest, now - max(changed, voiced)) }
      words = new
      changed = now
    }
    guard !new.isEmpty else {
      (began, longest) = (nil, 0)
      return false
    }
    let start = began ?? now
    began = start
    let wait = Self.wait(Self.shape(text, command: command, answers: answers), words: new.count, longest: longest)
    // A fan or a TV can sound like a voice for ever. Without a new word that doesn't count.
    return now - max(voiced, changed) >= wait || now - changed >= wait + 4
  }
  public mutating func clear() { self = TurnEnd() }

  /// How many seconds of silence mean that they are done.
  public static func wait(_ shape: Shape, words: Int, longest: Double) -> Double {
    if shape == .order { return 0.7 }
    var wait: Double
    switch shape {
    case .order: wait = 0.7
    case .command: wait = 1.0
    case .question: wait = 1.8
    case .sentence: wait = 2.0
    case .loose: wait = 3.5
    case .open: wait = 6.5
    }
    // Somebody who explains something has more to say than somebody who gives an order.
    if words > 25 { wait += 0.8 }
    if shape != .command { wait = max(wait, min(longest * 1.2 + 0.3, 5)) }
    return min(wait, most)
  }

  public static func shape(_ text: String, command: Bool = false, answers: Bool = false) -> Shape {
    let words = plain(text)
    guard let last = words.last else { return .open }
    let all = words.joined(separator: " ")
    // “No” is an answer when something was asked. Otherwise more comes: “No, I want you to text mom.”
    if orders.contains(all) || answers { return .order }
    let end = text.trimmingCharacters(in: .whitespaces).last
    if fillers.contains(last) { return .open }
    if opens.contains(last) { return end == "?" && stranded.contains(last) ? .loose : .open }
    if words.count > 1, openPairs.contains(words.suffix(2).joined(separator: " ")) { return .open }
    if command { return .command }
    // One or two words are seldom all of it: “In Claude.”
    if words.count < 3 { return .loose }
    return end == "?" ? .question : end == "." || end == "!" ? .sentence : .loose
  }
  /// One text from what was said between pauses. The speech model ends a sentence at every long pause, so
  /// “to, um. Write a poem” goes on without the stop. `names` keep their capital.
  public static func joined(_ parts: [String], names: Set<String> = []) -> String {
    var words = parts.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
    for i in words.indices.dropLast() where words[i].hasSuffix(".") {
      guard let said = plain(words[i]).last, fillers.contains(said) || leading.contains(said) else { continue }
      words[i].removeLast()
      let next = words[i + 1], word = plain(next).first ?? ""
      if word == "i" || word.hasPrefix("i'") || names.contains(word) || next.dropFirst().contains(where: \.isUppercase) { continue }
      words[i + 1] = next.prefix(1).lowercased() + next.dropFirst()
    }
    return words.joined(separator: " ")
  }
  /// The request without “um” and other certain filler, for Swoop to act on. Nil when there was nothing else.
  public static func request(_ text: String) -> String? {
    if plain(text).allSatisfy(fillers.contains) { return nil }
    // “Claude to, um, write” leaves a comma that belonged to the “um”.
    let clean = Polish.basic(text).split(separator: " ").map { word in
      word.hasSuffix(",") && ["the", "a", "an", "to", "of", "my", "your", "with", "into"].contains(plain(String(word)).last) ? word.dropLast() : word
    }.joined(separator: " ")
    return clean.isEmpty ? text : clean
  }
  /// Always followed by more. “Log in.” and “I think so.” are whole.
  private static let leading: Set<String> = [
    "the", "a", "an", "and", "or", "but", "because", "if", "my", "your", "our", "their", "his", "to", "of", "with", "for", "from", "into", "onto",
    "i", "we", "they", "i'm", "it's",
  ]
  static func plain(_ text: String) -> [String] {
    text.lowercased().replacingOccurrences(of: "’", with: "'").split { !($0.isLetter || $0.isNumber || $0 == "'") }.map(String.init)
  }

  private static let orders: Set<String> = [
    "stop", "stop it", "stop that", "stop everything", "cancel", "cancel that", "never mind", "hold on", "bye", "goodbye", "bye bye", "hang up",
    "okay bye", "thanks bye",
  ]
  private static let fillers: Set<String> = ["um", "uh", "uhm", "umm", "er", "erm", "hmm", "hm", "mm", "ah"]
  /// Words that hardly ever come last. This was counted in about 3,000 finished dictations.
  private static let opens: Set<String> = [
    "the", "a", "an", "and", "or", "but", "so", "because", "if", "when", "where", "which", "while", "than", "as", "into", "through", "onto",
    "my", "your", "our", "their", "his", "i", "we", "they", "he", "she", "i'm", "it's", "you're", "we're", "they're", "there's", "that's", "what's",
    "i'll", "you'll", "we'll", "i've", "i'd", "don't", "doesn't", "can't", "would", "should", "could", "will", "can", "have", "has", "just", "also", "make", "keep",
    "give", "every", "any", "some", "very", "really", "maybe", "basically", "gonna", "then", "with", "to", "of", "for", "from", "at", "in",
    "like", "says", "saying", "called", "between", "until", "by", "is", "are", "was", "were", "be", "how", "whether", "tell", "add", "put",
    "little", "able", "kind", "new", "let", "let's", "still", "another", "even", "super", "whole", "few", "during", "being", "did", "under",
  ]
  /// The same words can end a question: “What is this for?”
  private static let stranded: Set<String> = ["for", "from", "with", "at", "in", "to", "of", "like", "is", "are", "was", "be", "called", "by", "can", "will", "should"]
  private static let openPairs: Set<String> = ["you know", "i mean", "i think", "i guess", "kind of", "sort of", "such as", "or something", "let me", "i want", "i need", "or no", "sorry no"]
}
