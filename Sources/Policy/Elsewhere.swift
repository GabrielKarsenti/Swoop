import Foundation

/// Which of the person's computers a request is for. “On my PC, open Notepad” goes to the PC, and
/// everything that doesn't name another computer stays here.
public struct Elsewhere: Equatable, Sendable {
  /// The computer, as it is listed.
  public var computer: String
  /// What to do there, without the part that says where.
  public var request: String

  /// `computers` are the names of the paired ones. With two that fit, it is nobody's, so nothing happens on the wrong one.
  public init?(_ text: String, computers: [String]) {
    let whole = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "’", with: "'")
    guard !computers.isEmpty, !whole.isEmpty else { return nil }
    let place = #"(?:on|using|with) (?:my |the )?"#
    for (spoken, computer) in Self.names(computers) {
      // “sams mac mini 2” is also “Sam's Mac-mini (2)”.
      let name = place + spoken.map { $0 == " " ? #"[^\p{L}\p{N}]{0,4}"# : $0 == "s" ? "'?s" : String($0) }.joined() + #"["”)]*(?![\p{L}\p{N}])"#
      // “On my PC, open Notepad” or “Open Notepad on my PC.”
      for pattern in [#"^(?:swoop,? )?(?:please )?"# + name + #"(?:,| please,?)? +(?=\S)"#, #",? +"# + name + #"(?:,? please)?[.!?]*$"#] {
        guard let found = whole.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
        let rest = whole.replacingCharacters(in: found, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        // “Turn on my PC” and “What is on my PC?” are about the computer, not for it.
        let last = rest.split(separator: " ").last.map { $0.lowercased() } ?? "is"
        guard !["turn", "switch", "power", "log", "is", "are", "what's", "was"].contains(last) else { continue }
        (self.computer, request) = (computer, rest.prefix(1).uppercased() + rest.dropFirst())
        return
      }
    }
    return nil
  }

  /// What people call each computer: its own name, and “PC” or “Mac mini” when only one can be meant. Longest first.
  static func names(_ computers: [String]) -> [(spoken: String, computer: String)] {
    var found = computers.map { (spoken: plain($0), computer: $0) }
    for (kind, words) in [("mini", ["mac mini", "mini"]), ("pc", ["windows pc", "windows computer", "windows machine", "pc"])] {
      let of = computers.filter { isKind(kind, $0) }
      if of.count == 1 { found += words.map { (spoken: $0, computer: of[0]) } }
    }
    let count = Dictionary(grouping: found, by: \.spoken).mapValues { Set($0.map(\.computer)).count }
    return found.filter { !$0.spoken.isEmpty && count[$0.spoken] == 1 }.sorted { $0.spoken.count > $1.spoken.count }
  }
  private static func isKind(_ kind: String, _ name: String) -> Bool {
    let words = plain(name).split(separator: " ")
    // Windows names a PC “DESKTOP-4F2K9” or “LAPTOP-…” by itself.
    return kind == "pc" ? words.contains { ["pc", "windows", "desktop", "laptop"].contains($0) } && !words.contains("mac") : words.contains("mini")
  }
  /// “Sam’s-Mac-mini.local” → “sams mac mini”
  static func plain(_ name: String) -> String {
    var text = name.lowercased().replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
    if text.hasSuffix(".local") { text.removeLast(6) }
    return text.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
  }
}
