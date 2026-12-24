import Foundation

/// Corrects words the speech model often mishears in commands. Dictated text is never
/// changed this way, and typed requests never pass through here.
public enum Spoken {
  private static let rules: [(NSRegularExpression, String)] = [
    (#"\b(?:clod|claud|clawd|klaud)\b"#, "claude"),
    (
      #"\b(open|launch|switch to|go to|bring up|show|in|into|inside|ask|tell|using) (?:clot|clyde|clawed|clog|cloth|clad|claw|clout|cloud)\b"#,
      "$1 claude"
    ),
    (#"\bcloud code\b"#, "claude code"),
    (#"\b(?:chat|chad|chatty) ?(?:gpt|gbt|gtp|g p t|g b t|pt)\b"#, "chatgpt"),
    (#"\b(open|launch|switch to|ask|bring up) (?:chat|chad)\b(?! (?:box|window|bar|with|settings))"#, "$1 chatgpt"),
    (#"\b(?:jamail|jmail|gmale|g male|gee mail|g mail|ge mail)\b"#, "gmail"),
    (#"\b(?:google crome|google chrom|crome|chrom|krome)\b"#, "chrome"),
    (#"\b(?:i message|imessage|i messages|imessages)\b"#, "messages"),
    (
      #"\bthese (sidebar|side bar|tab|page|window|prompt|search|chat|message|button|menu|app|box|next|previous|inbox|first|last)\b"#,
      "the $1"
    ),
    (#"^starting (?:a )?new\b"#, "start a new"), (#"^opening (?:a )?new\b"#, "open a new"),
    (#"\b(this|that|the|new|next|previous|last) (?:town|tap|tabb)\b"#, "$1 tab"),
    (#"\bmovie (it|this|that|the)\b"#, "move $1"), (#"\blaft\b"#, "left"),
    (#"\b(?:badtery|batery|baddery|battey|batterie)\b"#, "battery"),
    (#"^(?:rate|right|wright|rite) down\b"#, "write down"),
    (#"^((?:start|create|new|make|search)\b.+) and (claude|chatgpt|chrome)$"#, "$1 in $2"),
    // Separate sentences in one breath: “Open ChatGPT. Open Messages.”
    (
      #"[.!]\s+(?:and |then |and then )?(?=(?:open|go|switch|scroll|launch|write|type|press|click|close|search|start|show|new|move|put|bring|visit|hide|reload|select|copy|undo|find|take|play|pause|what|where|how|who|when|is|am|do|can|read)\b)"#,
      " then "
    ),
  ].map { (try! NSRegularExpression(pattern: "(?i)" + $0.0), $0.1) }

  public static func fix(_ raw: String) -> String {
    var text = raw
    for (pattern, better) in rules {
      text = pattern.stringByReplacingMatches(
        in: text, range: NSRange(text.startIndex..., in: text), withTemplate: better)
    }
    return text
  }
  static let writes: Set<String> = [
    "write", "wright", "wrighty", "writy", "writing", "righting", "rite", "writes", "right",
  ]
  private static let follows: Set<String> = [
    "a", "an", "the", "in", "into", "inside", "down", "out", "me", "my", "this", "prompt",
    "message", "note", "text", "reply", "email", "that", "comment",
  ]
  /// “wright prompt” means “write prompt”, one word for one word.
  static func verbs(_ words: [String]) -> [String] {
    words.indices.map { n in
      guard writes.contains(words[n]), words[n] != "write" else { return words[n] }
      let next = n + 1 < words.count ? words[n + 1] : ""
      return follows.contains(next) || (next.isEmpty && words[n] != "right") ? "write" : words[n]
    }
  }
}

/// Lets the recognizer rest while nobody is talking, so an open mic costs almost nothing.
public struct Hush: Sendable {
  private var floor: Float = 0.004
  private var quiet = 0
  public init() {}
  /// `talking` keeps listening through the pause that ends a sentence.
  public mutating func isIdle(_ level: Float, talking: Bool) -> Bool {
    // Follow a quieter room at once and a louder one slowly.
    floor = level < floor ? floor * 0.7 + level * 0.3 : min(floor * 1.004 + 0.000002, 0.05)
    let loud = level > max(0.0009, floor * 1.6)
    quiet = loud || talking ? 0 : quiet + 1
    return quiet > 14
  }
}

/// Whether someone spoke in the sentence being heard. The speech model can make up a word, often
/// a “thank you” in some language, from the faint noise of a quiet phone line.
public struct Voiced: Sendable {
  private var floor: Float = 0.004
  private var quiet = 0
  private var loud = 0
  private var earlier = 0
  public init() {}
  /// Two tenths of a second, less than the shortest “no”.
  public var isReal: Bool { loud > 1 }
  /// The sound in order, a tenth of a second at a time.
  public mutating func hear(_ level: Float) {
    floor = level < floor ? floor * 0.7 + level * 0.3 : min(floor * 1.004 + 0.000002, 0.05)
    guard level > max(0.0012, floor * 1.8) else {
      quiet += 1
      return
    }
    if quiet > 3 { earlier = loud }
    quiet = 0
    loud += 1
  }
  /// The sentence is over. What was said after its last pause belongs to the next one.
  public mutating func next() {
    loud = quiet > 3 ? 0 : loud - earlier
    earlier = 0
  }
}
