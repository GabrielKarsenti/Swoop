import Foundation

/// What Swoop says on a call, and how it keeps from listening to itself.
public enum CallVoice {
  static let silent: Set<String> = ["", "ready on this mac", "done", "stopped", "stopped still listening", "listening", "microphone off"]

  /// What to say when the Mac goes from one moment to the next. Nil when there is nothing new.
  public static func line(_ old: MacState, _ new: MacState) -> String? {
    if let question = new.question {
      guard question.id != old.question?.id else { return nil }
      guard !question.yes.isEmpty else { return readable(question.title) }
      // A file's path is there to read, not to hear.
      let details = question.details.components(separatedBy: .newlines).filter { !$0.hasPrefix("/") && !$0.hasPrefix("~/") }.joined(separator: "\n")
      let what = [question.title, details].filter { !$0.isEmpty }.joined(separator: ".\n")
      return readable(what, limit: 300) + " Is that right?"
    }
    guard !new.busy else { return nil }
    let finished = old.busy || old.question != nil
    if new.failed {
      return finished || !old.failed && new.status != old.status ? readable(new.status) : nil
    }
    // A timer that went off is news too, without a request before it. What was said already stands below it.
    if !new.answer.isEmpty {
      let said = finished ? "" : old.failed ? old.status : old.answer
      guard !said.isEmpty else { return readable(new.answer) }
      // A question that was settled goes out of it, and that is nothing to say.
      if said.contains(new.answer) { return nil }
      if new.answer.hasPrefix(said + " ") || new.answer.hasPrefix(said + "\n") { return readable(String(new.answer.dropFirst(said.count))) }
      return readable(new.answer.hasSuffix("\n\n" + said) ? String(new.answer.dropLast(said.count + 2)) : new.answer)
    }
    guard finished else { return nil }
    switch Rules.normal(new.status) {
    case "done": return "Done."
    case "cancelled", "cancelled still listening": return "Cancelled."
    case let status: return silent.contains(status) ? nil : readable(new.status)
    }
  }

  /// Text without the marks that only make sense on a screen.
  public static func readable(_ text: String, limit: Int = 480) -> String {
    var text = text
    for (find, put) in [
      (#"```[\s\S]*?(?:```|$)"#, " The code is on your screen. "), (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"),
      (#"https?://(?:www\.)?([^/\s)]+)\S*"#, "$1"), (#"(?m)^\s*(?:#{1,6}|>|[-*•]|\d+[.)])\s+"#, ""),
      (#"[*_`|]+"#, ""),
    ] {
      text = text.replacingOccurrences(of: find, with: put, options: .regularExpression)
    }
    let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
      .map { $0.last.map { ".!?:;,…".contains($0) } == true ? $0 : $0 + "." }
    let whole = lines.joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    guard whole.count > limit else { return whole }
    var short = ""
    for piece in pieces(whole, limit: limit) {
      guard short.count + piece.count < limit else { break }
      short += (short.isEmpty ? "" : " ") + piece
    }
    return (short.isEmpty ? String(whole.prefix(limit)) : short) + " The rest is on your screen."
  }

  /// Sentences, so the first one can be heard while the next is being made.
  public static func pieces(_ text: String, limit: Int = 220) -> [String] {
    var pieces = [String]()
    var current = ""
    func close() {
      let piece = current.trimmingCharacters(in: .whitespaces)
      if !piece.isEmpty { pieces.append(piece) }
      current = ""
    }
    for word in text.split(separator: " ") {
      if current.count + word.count + 1 > limit { close() }
      current += (current.isEmpty ? "" : " ") + word.prefix(limit)
      // A very short sentence goes with the next one.
      if let last = word.last, ".!?…".contains(last), current.count > 24 { close() }
    }
    close()
    return pieces
  }

  private static let agrees: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "correct", "yes please", "yes it is", "yes do that"]
  private static let refuses: Set<String> = ["no", "nope", "no thanks", "no thank you", "don t", "no don t", "no cancel", "cancel", "cancel that", "never mind"]
  /// The plain answer to “Is that right?”.
  public static func reply(_ text: String) -> Bool? {
    let text = Rules.normal(text)
    return agrees.contains(text) ? true : refuses.contains(text) ? false : nil
  }

  /// Whether the phone’s microphone picked up Swoop itself. Everything it says could also be a
  /// command, so words that Swoop just said don’t count. “Stop” always does.
  public static func isEcho(_ heard: String, of spoken: String) -> Bool {
    let heard = Rules.normal(heard).split(separator: " ")
    let spoken = Rules.normal(spoken).split(separator: " ")
    guard !heard.isEmpty, !spoken.isEmpty, !Rules.isStop(heard.joined(separator: " ")) else { return false }
    // The longest run of words in the same order.
    var row = [Int](repeating: 0, count: spoken.count + 1)
    for word in heard {
      var corner = 0
      for (n, other) in spoken.enumerated() {
        let above = row[n + 1]
        row[n + 1] = word == other ? corner + 1 : max(above, row[n])
        corner = above
      }
    }
    return Double(row[spoken.count]) >= Double(heard.count) * 0.7
  }
}

/// How much picture the connection can take. Pictures wait on the Mac, never on the way.
public struct Pace: Equatable, Sendable {
  public static let most = 16_000_000, least = 1_200_000
  public private(set) var bitrate: Int
  public private(set) var waiting = 0
  private var held = 0
  private var checked: Double?
  public init(bitrate: Int = 8_000_000) { self.bitrate = bitrate }

  /// About an eighth of a second may be under way at once.
  public var isClear: Bool { waiting < max(60_000, bitrate / 64) }
  public mutating func send(_ bytes: Int) { waiting += bytes }
  public mutating func arrive(_ bytes: Int) { waiting = max(0, waiting - bytes) }
  /// A new picture had to wait.
  public mutating func hold() { held += 1 }
  /// Once a second: true when the bitrate changed.
  public mutating func adjust(at time: Double) -> Bool {
    guard let last = checked else {
      checked = time
      return false
    }
    guard time - last >= 1 else { return false }
    checked = time
    let before = bitrate
    if held > 6 {
      bitrate = max(Self.least, bitrate * 7 / 10)
    } else if held == 0 {
      bitrate = min(Self.most, bitrate * 23 / 20)
    }
    held = 0
    return bitrate != before
  }
}
