import Foundation

extension ScreenAsk {
  /// As much as fits on a phone. What is longer is said to be cut, so nobody says yes to half of it without knowing.
  static let most = 2400
  /// Nil when it isn't clear which button is the yes and which the no.
  public init?(_ question: Approval.Question, from asker: String, id: UUID = UUID()) {
    guard let answers = Approval.answers(question), !question.words.allSatisfy(\.isWhitespace) else { return nil }
    let label = question.buttons[answers.yes].trimmingCharacters(in: .whitespacesAndNewlines)
    let (title, rest) = Approval.parts(question)
    var (details, notes) = (rest, [String]())
    if Approval.holdsKey(title + "\n" + rest) {
      // It isn't sent anywhere, not even here. The picture shows it.
      details = ""
      notes.append("It has a password or a key in it. Read it on the picture.")
    } else if details.count > Self.most {
      details = String(details.prefix(Self.most)) + "…"
      notes.append("It is longer than this. Read the rest on the picture.")
    }
    if question.buttons.contains(where: Approval.hides) { notes.append("Part of it is folded away on your Mac.") }
    self.init(
      id: id, asker: asker, title: Approval.holdsKey(title) ? asker + " asks for your yes" : String(title.prefix(300)), details: details,
      note: notes.joined(separator: " "), yes: answers.isPlain ? "Approve" : String(label.prefix(40)))
  }
}

extension Approval {
  /// The buttons a person means with “approve” and “deny”. Of several that say yes, it is the one that counts only this once.
  /// Nil when that isn't clear, and then they press it on the picture. This is only for an answer they give themself.
  public static func answers(_ question: Question) -> (yes: Int, no: Int, isPlain: Bool)? {
    let labels = question.buttons.map(plain)
    let firm = ["deny", "deny once", "don t allow", "dont allow", "decline", "reject", "refuse", "no"]
    guard let no = labels.firstIndex(where: firm.contains) ?? question.buttons.firstIndex(where: isNo) else { return nil }
    func only(_ fits: (Int) -> Bool) -> Int? {
      let found = question.buttons.indices.filter(fits)
      return found.count == 1 ? found[0] : nil
    }
    if let yes = only({ isYes(question.buttons[$0]) }) ?? only({ isYes(question.buttons[$0]) && labels[$0].range(of: #"\b(?:once|this time|one time)$"#, options: .regularExpression) != nil }) { return (yes, no, true) }
    // “OK” is a yes only beside macOS's own “Don’t Allow”.
    if ["don t allow", "dont allow"].contains(labels[no]), let yes = only({ labels[$0] == "ok" }) { return (yes, no, true) }
    guard !question.buttons.contains(where: isYes), let yes = only({ offers(question.buttons[$0]) }) else { return nil }
    return (yes, no, false)
  }
  /// The question, and everything else it says.
  static func parts(_ question: Question) -> (title: String, rest: String) {
    let lines = said(question)
    guard let start = lines.firstIndex(where: opens) ?? lines.firstIndex(where: { $0.contains("?") }) ?? lines.indices.first else { return (question.words, "") }
    var end = start
    // “Allow Garden to run”, “list_plants”, “tool?”
    if opens(lines[start]), !lines[start].contains("?"), let last = lines[start...].prefix(8).firstIndex(where: { $0.hasSuffix("?") }), lines[start...last].allSatisfy({ $0.count < 80 }) { end = last }
    // Commands keep their lines.
    let whole = question.text.filter { !flat($0).isEmpty && !labels.contains(flat($0)) }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    return (lines[start...end].joined(separator: " "), (whole[..<start] + whole[(end + 1)...]).joined(separator: "\n"))
  }
}
