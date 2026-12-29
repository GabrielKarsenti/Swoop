import Foundation

/// Tells a plain report, such as “Opened Messages”, from something the person wants to read.
/// A report needs no answer, so it goes away by itself. Whatever is unclear stays.
public enum Notice {
  /// How long a report stays, in seconds.
  public static let time = 5.0

  /// `written` means Swoop meant it as an answer. `asked` is the request it belongs to.
  public static func passes(_ text: String, written: Bool, asked: String = "") -> Bool {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // “Dropped “What’s on my calendar?”.” asks nothing.
    let own = text.replacing(#/“[^“”]*”/#, with: "")
    guard !text.isEmpty, !own.contains("?"), !text.contains(where: \.isNewline) else { return false }
    guard written else { return true }
    guard text.count <= 120, !wantsWords(asked) else { return false }
    let words = Rules.normal(text).split(separator: " ").map(String.init)
    guard var first = words.first else { return false }
    // “I’ve sent it”, “it’s open”, “that’s done”.
    if ["i", "it", "that", "all"].contains(first) {
      let rest = words.dropFirst().drop { ["ve", "have", "just", "s", "is", "now", "already", "m"].contains($0) }
      first = rest.first ?? ""
    }
    return reports.contains(first)
  }
  private static let reports: Set<String> = [
    "opened", "open", "closed", "sent", "done", "typed", "wrote", "pasted", "copied", "pressed", "clicked", "selected", "scrolled",
    "set", "turned", "switched", "changed", "added", "moved", "saved", "deleted", "removed", "renamed", "created", "started",
    "stopped", "paused", "playing", "muted", "unmuted", "finished", "submitted", "posted", "replied", "booked", "cancelled",
    "canceled", "installed", "updated", "marked", "archived", "downloaded", "minimized", "maximized", "went", "ready",
  ]
  /// They asked to be told or shown something, so the answer is for reading, however short it is.
  private static func wantsWords(_ asked: String) -> Bool {
    Rules.normal(asked).range(
      of: #"^(?:(?:hey |ok |okay )?swoop )?(?:who|what|when|where|why|how|which|whose|is|are|am|was|were|do|does|did|has|have|should)\b|\b(?:tell me|show me|give me|let me know|remind me|explain|summari[sz]e|list|read (?:me|it|this|that))\b"#,
      options: .regularExpression) != nil
  }
}
