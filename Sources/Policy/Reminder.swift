import Foundation

/// Small models follow what stands at the very end best. So the one or two rules that matter for this
/// request are said once more there, chosen from the person's own words.
public enum Reminder {
  /// “Open the email from Leo”, and nothing after that.
  static func onlyOpens(_ said: String) -> Bool {
    said.range(of: #"^(?:(?:hey |ok |okay )?swoop,? |please |can you |could you )*(?:open|pull up|bring up|go to|show me|show)\b"#, options: .regularExpression) != nil
      && said.range(of: #"\b(?:and|then|how|write|reply|send|play|type|tell|ask)\b|[,\n]"#, options: .regularExpression) == nil
  }
  /// A question, or something to look for, whose answer can be further down the page.
  static func asksAbout(_ text: String) -> Bool {
    text.range(of: #"^(?:(?:hey |ok |okay )?swoop,? |please |can you |could you |and )*(?:what|when|where|who|whose|which|why|how (?:many|much|long|old|often)|is there|are there|does|did|do (?:they|we|i)|find|look for|read|summari[sz]e|tell me (?:what|when|where|who|which|how|if|about))\b"#, options: .regularExpression) != nil
  }
  /// `boxes` are the text boxes of the window in front that can be filled in. `failed` is the last thing that went wrong,
  /// `repeats` means that the same step led to the same screen, and `turn` counts the looks for this request.
  public static func line(for said: String, boxes: [Control] = [], failed: String? = nil, repeats: Bool = false, turn: Int = 1) -> String {
    let text = said.lowercased().replacingOccurrences(of: "’", with: "'")
    func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    var all = [String]()
    if has(#"\b(?:show me how|teach me|walk me through|where do i (?:click|press|find))\b"#) {
      all.append("They want to do it themselves: use teach on the item, and don't press it.")
    }
    let isPrompt = Consent.sendsPrompt(said)
    let isFree = FullAccess.isOn
    if !isPrompt, Consent.keepsBack(said) || !isFree && has(#"\b(?:don't send|do not send|not send|see it first|before (?:it|you) (?:goes|send))\b"#) {
      all.append("They want to see it first: write it and stop, no send.")
    } else if isFree ? !Consent.isTied(said) : !Consent.waits(said),
      isPrompt || has(#"\bsend (?:it|that|this|the draft)\b|^(?:text|tell|message|email) (?!(?:me|us|from|box|field|about|in|on|app|thread)\b)|\bask it\b|\btell (?:it|him|her|them)\b"#)
    {
      all.append("They want it sent: once it is written in its box, use send.")
    }
    if isFree, turn == 1, Consent.isTied(said) {
      all.append("Part of this may be for later or depend on something. For a later time use later, check a condition yourself, and do the rest now.")
    }
    if isFree, AwakeWish.isNamed(in: said), turn == 1 {
      all.append("To keep the Mac awake, use awake.")
    }
    let isNoctal = AwakeWish.namesNoctal(in: said)
    if turn == 1, isNoctal || AwakeWish.mayNameNoctal(in: said) {
      all.append((isNoctal ? "" : "A name that makes no sense here may be Noctal, misheard. ") + "Noctal is your own part that keeps the Mac awake, and no app of its own. Turn it on and off with awake. Its pages are open Noctal, open Noctal settings, open Noctal usage and open Noctal chats. What is on them only the user changes.")
    }
    if has(#"\b(?:when (?:this|it|that)(?:'s| is| has)? (?:done|finished|ready|over)|tell me when|let me know (?:when|once)|watch for)\b"#) {
      all.append("Use watch for the waiting part.")
    }
    if has(#"\b(?:drag|reorder|rearrange|resize)\b|\bmove\b.*\b(?:into|onto|above|below|under|folder|section|group|column|trash)\b"#) {
      all.append("To move something with the mouse, use drag A to B with more true, one thing at a time, and check that it landed.")
    }
    // Only when they said a number. Said for every purchase, it made small models ask first.
    if has(#"\b(?:buy|order|purchase|book|reserve|get)\b.*\b(?:one|two|three|four|five|six|seven|eight|nine|ten|[1-9]\d?)\b"#) {
      all.append("They said how many they want. When the screen shows another number, change it there first, and order after that. Don't ask them.")
    }
    if !Access.allows(.passwordBoxes), has(#"\b(?:password|passcode|pin code|login code|verification code)\b"#) {
      all.append("Passwords and codes are the user's own: don't type one and don't press Sign in for them. Say what they have to fill in.")
    }
    // A search or address bar is part of every window and no part of a form.
    let boxes = boxes.filter { $0.label.range(of: #"(?i)\b(?:search|address and|url|location bar)\b"#, options: .regularExpression) == nil }
    if boxes.count > 1, boxes.count < 9 {
      all.append("Several boxes are open, so name the one you mean: " + boxes.map { "type \($0.id): … for " + $0.label.prefix(40) }.joined(separator: ", ") + ".")
    }
    if failed == nil, !repeats, asksAbout(text) {
      all.append("If they ask about the page in front and the answer isn't in what you see, use scroll down with more true. Never say it isn't there, and never offer to press something, before you scrolled to the end.")
    }
    if let failed {
      all.append(failed.contains("find a text box") ? "There is no box to write in yet: first press what opens one."
        : failed.hasPrefix("FAILED: Scroll") ? "There is nothing more that way. Answer from what you have read, or say that it isn't there."
        : failed.hasPrefix("FAILED: Drag") ? "Don't repeat that same drag. Look first, then hold longer with drag 1s A to B, or rightclick it and choose Move."
        : "Don't repeat the step that FAILED. Use point, a key or the menu.")
    }
    if repeats {
      all.append("Your last step changed nothing on the screen, so there is nothing left to press there. Look first whether what they asked for is done already. If so, answer with do [] and more false.")
    } else if turn > 1, failed == nil, onlyOpens(text) {
      // Small models go on pressing things in what they opened.
      all.append("They only want it opened. When its words are on the screen now, it is done: answer with do [] and more false.")
    }
    return all.isEmpty ? "" : "REMEMBER: " + all.joined(separator: " ") + "\n"
  }
}

/// Notices when the same steps lead to the same screen again. Without it, a model that doesn't see that it is done
/// clicks the same line forty times.
public struct Circles: Sendable {
  private var seen = [String: Int]()
  /// How often this very round was there before.
  public private(set) var times = 0
  public init() {}
  /// `steps` is what happened since the last look, and `screen` what the window shows now.
  public mutating func look(after steps: [String], screen: String) {
    // Rounds without a step are counted elsewhere.
    guard steps.contains(where: { $0.hasPrefix("did: ") }) else { return times = 0 }
    let round = steps.joined(separator: "\n") + "\n" + screen
    times = seen[round, default: 0]
    seen[round] = times + 1
  }
}

/// “press 11 Lab Safety”. A number is easy to get wrong and a name isn't, so when 11 is something else and
/// exactly one other item has that name, that one is meant.
public enum Listed {
  private static func words(_ text: String) -> [String] { Rules.normal(text).split(separator: " ").map(String.init) }
  /// How well an item goes by that name, from 0 to 2.
  static func fit(_ name: String, _ label: String) -> Double {
    let want = words(name), has = words(label)
    guard !want.isEmpty, !has.isEmpty else { return 0 }
    let share = Double(want.filter(has.contains).count) / Double(want.count)
    return share + (has.starts(with: want) || want.starts(with: has) ? 0.5 : 0) + (has == want ? 0.5 : 0)
  }
  public static func settle(_ number: Int, _ name: String?, in items: [Control]) -> Int {
    guard let name, !words(name).isEmpty else { return number }
    // The very same name decides, before one that is only similar.
    let same = items.filter { words($0.label) == words(name) }.map(\.id)
    if same.contains(number) { return number }
    if same.count == 1 { return same[0] }
    if let there = items.first(where: { $0.id == number }), fit(name, there.label) >= 0.6 { return number }
    let ranked = items.map { ($0.id, fit(name, $0.label)) }.sorted { $0.1 > $1.1 }
    guard let best = ranked.first, best.1 >= 0.75, ranked.count < 2 || best.1 > ranked[1].1 else { return number }
    return best.0
  }
  /// Whether the item with this number goes by that name at all. Before something is deleted, it has to.
  public static func isCalled(_ number: Int, _ name: String?, in items: [Control]) -> Bool {
    guard let name, !words(name).isEmpty, let there = items.first(where: { $0.id == number }) else { return true }
    return fit(name, there.label) >= 0.5
  }
}
