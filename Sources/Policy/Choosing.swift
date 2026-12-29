import Foundation
import os

/// What kind of thinking something takes. It decides which model answers.
public enum Job: Sendable {
  /// Telling what a message is, or checking now and then whether something in a window is done.
  case small
  /// Opening, pressing, filling in, finding something in the person's own things.
  case everyday
  /// Prompts for an AI and other writing, questions that take knowledge, and what costs something when it goes wrong.
  case deep

  public init(_ said: String) {
    self = Engine.isHard(said) || Consent.sendsPrompt(said) || Self.isWriting(said) || Self.isQuestion(said) ? .deep : .everyday
  }
  private static func has(_ text: String, _ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
  /// Text of some length that has to be good, not “write hello”.
  static func isWriting(_ said: String) -> Bool {
    let text = Rules.normal(said)
    return has(text, #"\b(?:draft|compose|rewrite|reword|proofread|brainstorm|outline|summari[sz]e|translate)\b"#)
      || has(text, #"\bwrite\b.*\b(?:email|letter|essay|story|post|report|summary|paragraph|speech|bio|poem|script|review|description|article|message|reply|response|code|function|prompt)\b"#)
      || has(text, #"\b(?:make|improve|optimi[sz]e|fix|clean up|polish|turn)\b.*\bprompt\b(?! (?:box|field|bar|button))"#)
  }
  /// It takes knowledge or working out. What is on the screen or in their own things only has to be read.
  static func isQuestion(_ said: String) -> Bool {
    let text = Rules.normal(said).replacingOccurrences(
      of: #"^(?:(?:hey|ok|okay|so|and|um|uh|well|swoop|please|quick question|can you|could you|would you|do you know|i wonder|tell me) )+"#, with: "", options: .regularExpression)
    if has(text, #"\b(?:explain|compare|quiz me|teach me|solve|calculate|derive|prove|analy[sz]e|recommend|pros and cons|difference between|figure out|what does .* mean|should i)\b|^why\b"#) { return true }
    guard has(text, #"^(?:what|when|where|who|whose|which|how|is|are|was|were|does|do|did|can|could|will|would|if)\b|\b(?:what|how (?:many|much|long|far|fast|do|does)|why)\b.*$"#) else { return false }
    return !has(text, #"\b(?:this|these|here|on (?:my|the) (?:screen|page)|(?:my|the|any|new|next|last|latest) (?:\w+ )?(?:page|window|screen|tabs?|button|app|calendar|schedule|inbox|emails?|mail|messages?|notes?|files?|folders?|downloads?|desktop|documents?|mac|computer|battery|volume|wifi|grades?|class(?:es)?|homework|assignments?|orders?|accounts?|meetings?|events?|reminders?|notifications?|reviews?)|due|unread|playing|open|weather)\b"#)
  }
}

/// The models Swoop can think with.
public enum Engine: String, CaseIterable, Sendable {
  /// Through the Claude plan, from the lightest to the one that knows the most.
  case haiku, sonnet, opus
  /// Through the ChatGPT plan, the light one and the strong one.
  case luna, sol
  /// On this Mac. It costs nothing and works without the internet.
  case local

  public var isClaude: Bool { [.haiku, .sonnet, .opus].contains(self) }
  public var isChatGPT: Bool { self == .luna || self == .sol }
  public var isStrong: Bool { self == .opus || self == .sol }
  /// How Swoop names it to the person.
  public var title: String {
    switch self {
    case .haiku: "Claude Haiku"
    case .sonnet: "Claude Sonnet"
    case .opus: "Claude Opus"
    case .luna: "ChatGPT Luna"
    case .sol: "ChatGPT Sol"
    case .local: "this Mac"
    }
  }

  public struct Plans: Equatable, Sendable {
    public var claude, chatGPT, local: Bool
    public init(claude: Bool, chatGPT: Bool, local: Bool = true) { (self.claude, self.chatGPT, self.local) = (claude, chatGPT, local) }
    public func allows(_ engine: Engine) -> Bool { engine.isClaude ? claude : engine.isChatGPT ? chatGPT : local }
  }
  private static let chosen = OSAllocatedUnfairLock(initialState: Plans(claude: false, chatGPT: false))
  /// What the person turned on.
  public static var plans: Plans { chosen.withLock { $0 } }
  public static func use(_ change: @Sendable (inout Plans) -> Void) { chosen.withLock { change(&$0) } }

  /// Which to try, in this order. When one can't be reached or its limit is used up, the next one goes on.
  public static func order(_ plans: Plans, for job: Job) -> [Engine] {
    let all: [Engine] =
      switch job {
      case .small: [.haiku, .luna, .local]
      case .everyday: [.sonnet, .luna, .local]
      case .deep: [.opus, .sol, .sonnet, .luna, .local]
      }
    return all.filter { plans.allows($0) }
  }

  /// Where a mistake costs something, a conversation held for the person, and long requests with many parts.
  /// When another model gets stuck, the strongest one comes in as well.
  static func isHard(_ said: String) -> Bool {
    let words = Rules.normal(said)
    if words.split(separator: " ").count > 60 { return true }
    // What is only to be written or looked for isn't done.
    let start = words.range(of: #"\b(?:write|type|draft|says?|saying|text|tell|email|message|remind|search|look up|find|what|which|how|why|is|are|do|does|did)\b"#, options: .regularExpression)?.lowerBound ?? words.endIndex
    let deed = words[..<start]
    if deed.range(of: #"\b(?:buy|purchase|order|pay|book|reserve|transfer|subscribe|check out|unsubscribe)\b"#, options: .regularExpression) != nil { return true }
    return words.range(
      of: #"\b(?:(?:chat|talk|speak|negotiate|argue) with (?:their |the |a )?(?:\w+ )?(?:support|agent|customer service|service|representative)|live chat|negotiate)\b"#,
      options: .regularExpression) != nil
  }
}
