import Foundation

/// Something for later: “remind me in 20 minutes to check the oven” or “at 5 open Notes”.
public struct Later: Equatable, Sendable {
  public enum When: Equatable, Sendable {
    case after(Double)
    /// Hour and minute on a 24-hour clock. `sure` is false for “at 5”, which may be morning or evening.
    case at(Int, Int, sure: Bool, tomorrow: Bool)
    public func date(from now: Date, in calendar: Calendar = .current) -> Date {
      switch self {
      case .after(let seconds): return now.addingTimeInterval(seconds)
      case .at(let hour, let minute, let sure, let tomorrow):
        let day = tomorrow ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))! : now
        func next(_ hour: Int) -> Date {
          if tomorrow { return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)! }
          return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime)!
        }
        if sure || hour > 12 || hour == 0 { return next(hour) }
        // “Tomorrow at 9” is the morning. “At 5” is whichever comes first.
        if tomorrow { return next(hour < 7 ? hour + 12 : hour) }
        return min(next(hour % 12), next(hour % 12 + 12))
      }
    }
  }
  public let when: When
  public let text: String
  /// Only say it, and do nothing.
  public let says: Bool
  public init(_ when: When, _ text: String, says: Bool) {
    self.when = when
    self.text = text
    self.says = says
  }

  private static let numbers = [
    "a": 1.0, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
    "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "forty five": 45, "forty-five": 45, "sixty": 60, "ninety": 90, "half an": 0.5,
  ]
  private static let count = #"(?:\d{1,3}(?:\.\d)?|half an|forty[- ]five|an?|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty|sixty|ninety)"#
  private static let span = count + #"\s*(?:seconds?|secs?|minutes?|mins?|hours?|hrs?)(?: and a half)?"#
  private static let clock = #"(?:tomorrow )?at (?:noon|midnight|\d{1,2}(?::\d{2})?\s*(?:[ap]\.?m\.?)?)(?: tomorrow)?"#
  private static let time = "(?:in " + span + "|" + clock + ")"
  /// Requests that make sense with a delay. “Explain it in five minutes” isn't one.
  private static let verbs =
    "(?:open|play|pause|resume|close|quit|start|stop|send|text|message|email|show me|go to|press|click|mute|unmute|turn|check|scroll|type|run|lock|put)"

  /// “Text Maya that I’ll be there in 5 minutes” sends now, so words for someone never end in a delay.
  private static let quiet = "(?:open|play|pause|resume|close|quit|stop|mute|unmute|turn|lock)"

  public static func parse(_ raw: String) -> Later? {
    let text = raw.trimmingCharacters(in: CharacterSet(charactersIn: " \n.!"))
    guard text.count <= 300 else { return nil }
    func match(_ shape: String) -> [String]? {
      guard let finder = try? NSRegularExpression(pattern: "^(?:(?:please|can you|could you|hey|ok|okay) )*" + shape + "$", options: .caseInsensitive),
        let found = finder.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
      else { return nil }
      return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
    }
    let about = "(?:to|that|about|of)"
    if let part = match("(?:remind me|tell me) (" + time + "),? " + about + " (.+)") { return make(part[0], part[1], says: true) }
    if let part = match("remind me " + about + " (.+?),? (" + time + ")") { return make(part[1], part[0], says: true) }
    if let part = match("(" + time + "),? remind me " + about + " (.+)") { return make(part[0], part[1], says: true) }
    if let part = match("(?:set|start) an? (?:timer|alarm) (?:for |in )?(?:(" + span + ")|(" + clock + "))") {
      return make(part[0].isEmpty ? part[1] : "in " + part[0], over, says: true)
    }
    if let part = match("(" + time + "),? (" + verbs + " .+)") { return make(part[0], part[1], says: false) }
    if let part = match("(" + quiet + " .+?) (in " + span + ")") { return make(part[1], part[0], says: false) }
    return nil
  }
  /// “Send it” in five minutes would send whatever is in front by then, so it has to say what.
  public static func vague(_ text: String) -> Bool {
    Ear.confirms(text) != nil || Rules.normal(text).range(of: #"^(?:open|play|close|send|delete|buy|do|press|click|type) (?:it|this|that|them)(?: now| please| again)*$"#, options: .regularExpression) != nil
  }
  /// The way Claude writes it: “20m”, “2h”, “17:30” or “tomorrow 9:00”.
  public static func moment(_ raw: String) -> When? {
    let text = raw.lowercased().trimmingCharacters(in: .whitespaces)
    if let unit = text.last, let scale = ["s": 1.0, "m": 60, "h": 3600][unit], let number = Double(text.dropLast()), number > 0 {
      return number * scale <= 172_800 ? .after(number * scale) : nil
    }
    let tomorrow = text.hasPrefix("tomorrow ")
    let parts = text.replacingOccurrences(of: "tomorrow ", with: "").split(separator: ":").compactMap { Int($0) }
    guard parts.count == 2, (0...23).contains(parts[0]), (0...59).contains(parts[1]) else { return nil }
    return .at(parts[0], parts[1], sure: true, tomorrow: tomorrow)
  }
  private static func make(_ time: String, _ text: String, says: Bool) -> Later? {
    let time = time.lowercased()
    guard let when = time.hasPrefix("in ") ? wait(String(time.dropFirst(3))) : clock(time) else { return nil }
    let clean = text.trimmingCharacters(in: .whitespaces)
    return clean.isEmpty ? nil : Later(when, clean.prefix(1).uppercased() + clean.dropFirst(), says: says)
  }
  static func wait(_ text: String) -> When? {
    let half = text.hasSuffix(" and a half")
    let body = half ? String(text.dropLast(11)) : text
    guard let unit = body.range(of: #"\s*(?:sec|min|h)[a-z]*$"#, options: .regularExpression) else { return nil }
    let number = body[..<unit.lowerBound].trimmingCharacters(in: .whitespaces)
    guard var amount = Double(number) ?? numbers[number] else { return nil }
    if half { amount += 0.5 }
    let kind = body[unit].trimmingCharacters(in: .whitespaces)
    let seconds = amount * (kind.hasPrefix("s") ? 1 : kind.hasPrefix("m") ? 60 : 3600)
    return seconds >= 1 && seconds <= 172_800 ? .after(seconds) : nil
  }
  static func clock(_ text: String) -> When? {
    let tomorrow = text.contains("tomorrow")
    let body = text.replacingOccurrences(of: "tomorrow", with: "").replacingOccurrences(of: "at ", with: "")
      .replacingOccurrences(of: ".", with: "").trimmingCharacters(in: .whitespaces)
    if body == "noon" { return .at(12, 0, sure: true, tomorrow: tomorrow) }
    if body == "midnight" { return .at(0, 0, sure: true, tomorrow: tomorrow) }
    let evening = body.hasSuffix("pm")
    let named = evening || body.hasSuffix("am")
    let digits = (named ? String(body.dropLast(2)) : body).trimmingCharacters(in: .whitespaces).split(separator: ":").compactMap { Int($0) }
    guard let hour = digits.first, digits.count < 3, (digits.count == 1 || (0...59).contains(digits[1])), hour <= (named ? 12 : 23) else { return nil }
    let minute = digits.count == 2 ? digits[1] : 0
    return .at(named ? hour % 12 + (evening ? 12 : 0) : hour, minute, sure: named, tomorrow: tomorrow)
  }
  /// What a timer says when it goes off.
  public static let over = "Time’s up."
  /// “Cancel my timer”, “stop watching” or “cancel all my reminders”.
  public struct Cancel: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case watches, timers, reminders }
    public let kind: Kind
    /// All of that kind, and not only the one there is.
    public let isAll: Bool
    public init(_ kind: Kind, isAll: Bool) { (self.kind, self.isAll) = (kind, isAll) }
  }
  public static func cancels(_ raw: String) -> Cancel? {
    let text = Rules.normal(raw)
    if text.range(of: #"^(?:please )?stop (?:watching|waiting)(?: (?:it|that|this|for (?:it|that)))?$"#, options: .regularExpression) != nil {
      return Cancel(.watches, isAll: text.hasSuffix("ing"))
    }
    guard let found = text.wholeMatch(of: #/(?:please )?(?:cancel|clear|remove|delete|forget|stop|end) (all )?(?:of )?(?:my |the |that |this |those |these )?(timer|reminder|alarm|watch)(s|es)?/#) else { return nil }
    return Cancel(found.2 == "watch" ? .watches : found.2 == "reminder" ? .reminders : .timers, isAll: found.1 != nil || found.3 != nil)
  }
  /// “Stop watching the gate” or “cancel the reminder about the paint”: what it is about. Nil for anything else.
  public static func ending(_ raw: String) -> String? {
    let text = Rules.normal(raw)
    guard let start = text.range(
      of: #"^(?:please )?(?:(?:stop|quit) (?:watching|looking|waiting|checking|telling me|reminding me|letting me know|keeping an eye)|(?:cancel|clear|remove|delete|forget|end) (?:my |the |that |this )?(?:timer|reminder|alarm|watch))(?: (?:for|on|at|about|to|when|if|whether|every time|each time|of|that))* "#,
      options: .regularExpression)
    else { return nil }
    let rest = String(text[start.upperBound...]).trimmingCharacters(in: .whitespaces)
    return rest.isEmpty ? nil : rest
  }
  /// Whether they want Swoop itself to stop watching or reminding, whatever it is about. Only Swoop knows that nothing
  /// like that is set. “Cancel the reminder about the milk” may be one in another app.
  public static func isForSwoop(_ raw: String) -> Bool {
    Rules.normal(raw).range(of: #"^(?:please )?(?:stop|quit) (?:watching|waiting|telling me|reminding me|letting me know|keeping an eye)\b"#, options: .regularExpression) != nil
  }
  /// Which of these the words are about. Several when they fit equally well, and none when nothing does.
  public static func pick(_ words: String, from all: [String]) -> [Int] {
    let wanted = Set(Vault.tokens(words).filter { $0.count > 1 })
    guard !wanted.isEmpty else { return [] }
    let scores = all.map { text -> Int in
      let has = Vault.tokens(text)
      return wanted.filter { word in has.contains { $0 == word || word.count > 3 && $0.count > 3 && ($0.hasPrefix(word) || word.hasPrefix($0)) } }.count
    }
    guard let best = scores.max(), best > 0, best * 2 >= wanted.count else { return [] }
    return scores.indices.filter { scores[$0] == best }
  }
}
