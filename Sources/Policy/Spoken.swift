import Foundation

/// Corrects words the speech model often mishears in commands. Dictated text is never
/// changed this way, and typed requests never pass through here.
public enum Spoken {
  private static let rules: [(NSRegularExpression, String)] = [
    // Not “ask clause 4” or “the clause”.
    (#"\b(prompt|ask|tell|open|message|text|have|let|using) (?:clause|clods|klaus)\b(?! (?:\d|one|two|three|four|five|of|in the))"#, "$1 claude"),
    (#"\b(?:clod|claud|clawd|klaud)\b"#, "claude"),
    (
      #"\b(open|open up|launch|switch to|go to|back to|over to|bring up|pull up|show|in|into|inside|ask|tell|using) (?:clot|clyde|clawed|clog|cloth|clad|claw|clout|cloud)\b"#,
      "$1 claude"
    ),
    (#"\bcloud code\b"#, "claude code"),
    (#"\b(open|open up|launch|switch to|go to|back to|bring up|pull up|show|in|into|inside|ask|tell|using) (?:code x|code ex|co dex|codecs|codec|kodex|kodak|kodaks)\b"#, "$1 codex"),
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

  public static func fix(_ raw: String) -> String { apply(rules[...], to: raw) }
  /// The same for showing it. Sentences stay sentences.
  public static func names(_ raw: String) -> String { apply(rules.dropLast(), to: raw) }
  private static func apply(_ rules: ArraySlice<(NSRegularExpression, String)>, to raw: String) -> String {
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
