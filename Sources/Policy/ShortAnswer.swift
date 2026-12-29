import Foundation

/// “Go on”, “yes”, “no”, “forget it” and “stop”. The same few words fit several things that Swoop waits for, so what it
/// asked last decides what they are about.
public enum ShortAnswer: Equatable, Sendable {
  case goOn, yes, no, later, forget, stop

  public init?(_ text: String) {
    let words = Rules.normal(text)
    if Self.goes.contains(words) {
      self = .goOn
    } else if Self.forgets.contains(words) {
      self = .forget
    } else if Self.yeses.contains(words) {
      self = .yes
    } else if Self.noes.contains(words) {
      self = .no
    } else if Self.laters.contains(words) {
      self = .later
    } else if Rules.isStop(text), !Rules.stopsAll(text) {
      self = .stop
    } else {
      return nil
    }
  }
  /// The way `Rules.normal` writes them, for the ear.
  public static let goes = around(["go on", "continue", "carry on", "resume", "keep going", "go ahead", "unpause", "go on with it", "go on with that", "continue with it", "continue with that"], after: ["yes", "yeah"])
  public static let forgets = around(["forget it", "forget about it", "drop it"], after: ["no"])
  public static let yeses = around(["yes", "yeah", "yep", "yes please", "do it", "do that", "please do"], after: ["yes"])
  public static let noes = around(["no", "nope", "nah", "no thanks", "no thank you", "don t", "don t do it", "do not", "never mind", "nevermind", "forget that"], after: ["no"])
  public static let laters = around(["later", "maybe later", "not now", "not yet"], after: ["no"])
  /// These stop nothing. What runs stands still until they say “go on”.
  public static let holds = around(
    ["pause", "pause it", "pause that", "pause this", "pause the task", "hold on", "hold it", "hold up", "hang on"]
      + ["moment", "minute", "second", "sec"].flatMap { time in ["wait a ", "wait one ", "hold on a ", "hang on a ", "pause for a ", "one ", "just a ", "just one ", "give me a "].map { $0 + time } }, after: ["no"])
  /// The same, except during “Sending in 3…”. There it is a no.
  public static let waits = around(["wait"], after: ["no"])
  /// The same with “okay” in front or “please” behind.
  private static func around(_ words: [String], after more: [String]) -> Set<String> {
    let before = [""] + (["please", "ok", "okay", "swoop"] + more).map { $0 + " " }
    return Set(words.flatMap { word in before.flatMap { lead in ["", " please", " now", " swoop"].map { lead + word + $0 } } })
  }
}

/// What Swoop asked, and what a short answer is about then.
public struct Questions: Equatable, Sendable {
  /// This request holds still, one was interrupted before, the next in line waits, or everything rests.
  public enum About: Sendable { case hold, before, next, rest }
  /// The newest one last.
  private var order = [About]()
  /// Nothing came after the newest question, so a plain “no” can only be the answer to it.
  public private(set) var isFresh = false
  /// The bar shows what is open, until it is settled or they went on to something else.
  public private(set) var isShown = false
  public init() {}

  /// “Paused. Say “go on” when I should.” only tells them something, so “no” is no answer to it. Then `isQuestion` is false.
  public mutating func ask(_ about: About, isQuestion: Bool = true) {
    close(about)
    order.append(about)
    (isFresh, isShown) = (isQuestion, isQuestion)
  }
  /// They went on to something else.
  public mutating func moveOn() { (isFresh, isShown) = (false, false) }
  /// News or a reminder came up, and stands next to it.
  public mutating func getCompany() { isFresh = false }
  /// It doesn’t wait any more, whoever settled it.
  public mutating func close(_ about: About) {
    if order.last == about { isFresh = false }
    order.removeAll { $0 == about }
    if order.isEmpty { isShown = false }
  }
  public func asked(_ about: About) -> Bool { order.contains(about) }
  /// The one that counts. What only waits because the Mac fell asleep or the box was closed was never asked, so it comes last.
  public func newest(_ open: Set<About>) -> About? { order.last(where: open.contains) ?? [.hold, .before, .next, .rest].first(where: open.contains) }
  /// Nil when the words are about something else. “Go on” and “forget it” are the words Swoop asks for, so they count for as
  /// long as it waits. “Yes”, “no” and “stop” only count right after the question: later they are about what is on the
  /// screen by then. `soon` is what begins by itself in a moment. What was asked just now still comes before that.
  public func about(_ answer: ShortAnswer, open: Set<About>, soon: About? = nil) -> About? {
    let asked = isFresh && soon != .next ? order.last.flatMap { open.contains($0) ? $0 : nil } : nil
    if soon == .before, asked == nil || asked == .before { return soon }
    switch answer {
    case .goOn: return newest(open) ?? soon
    case .forget: return newest(open.intersection([.before, .next])) ?? soon
    // “Stop” ends what runs. It doesn’t throw away what waits in line.
    case .yes, .no, .later, .stop: return answer == .stop && asked != .before ? nil : asked
    }
  }
}
