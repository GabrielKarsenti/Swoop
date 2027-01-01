import Foundation

/// The note in which the person ticks what Swoop may do. It is theirs to edit, so only the ticks are ever changed
/// in it, and lines Swoop doesn't know are left alone and do nothing.
///
/// There is no line for Claude's own questions, and adding one does nothing. Claude can send Swoop requests, so it
/// would be answering itself.
public struct Controls: Equatable, Sendable {
  public static let name = "Claude Full Access Controls"

  /// Which of macOS's pop-ups get a yes, for any app that asks.
  public struct Pops: Equatable, Sendable {
    public var kinds: Set<Approval.Kind>
    /// Take “Always Allow” over “Allow” when both are there.
    public var always: Bool
    public init(_ kinds: Set<Approval.Kind> = [], always: Bool = false) { (self.kinds, self.always) = (kinds, always) }
    /// What can stay without asking the person again.
    public func common(_ other: Pops) -> Pops { Pops(kinds.intersection(other.kinds), always: always && other.always) }
    public func more(than other: Pops) -> Pops { Pops(kinds.subtracting(other.kinds), always: always && !other.always) }
    public var isEmpty: Bool { kinds.isEmpty && !always }
    /// What to say before these are turned on.
    public var risks: [String] {
      let asked = Approval.Kind.allCases.filter(kinds.contains).map(\.title)
      return (asked.isEmpty ? [] : ["Swoop presses Allow for every app that asks to " + asked.joined(separator: ", or to ") + ". A bad app gets it too, and you may not see that it asked."])
        + (always ? ["It picks Always Allow where macOS offers that, so the app keeps it and doesn’t ask again."] : [])
    }
    /// For the settings on the disk.
    public var words: [String] { kinds.map(\.rawValue).sorted() + (always ? ["always"] : []) }
    public init(words: [String]) { self.init(Set(words.compactMap(Approval.Kind.init)), always: words.contains("always")) }
  }
  public var access: Access
  public var pops: Pops
  public init(access: Access, pops: Pops) { (self.access, self.pops) = (access, pops) }

  static let always = "Choose Always Allow when macOS offers it"
  static func line(_ kind: Approval.Kind) -> String { kind.title.prefix(1).uppercased() + kind.title.dropFirst() }

  private enum Item { case access(Access), pop(Approval.Kind), always }
  /// A line with a box: what comes before the tick, whether it is ticked, and what it is about.
  private static func item(_ line: Substring) -> (head: Substring, on: Bool, tail: Substring, item: Item)? {
    guard let found = line.wholeMatch(of: #/(\s*[-*+] \[)(.)(\]\s+(.+?)\s*)/#) else { return nil }
    let words = Rules.normal(String(found.4))
    let item: Item
    if let option = Access.switches.first(where: { Rules.normal($0.title) == words }) {
      item = .access(option.access)
    } else if let kind = Approval.Kind.allCases.first(where: { Rules.normal(Self.line($0)) == words }) {
      item = .pop(kind)
    } else if words == Rules.normal(always) {
      item = .always
    } else {
      return nil
    }
    return (found.1, found.2 == "x" || found.2 == "X", found.3, item)
  }

  /// What the note says. A switch that isn't in it stays as it is now, and a pop-up that isn't in it is off. Nil when
  /// it has none of the lines, as when it is empty or half written.
  public init?(_ text: String, now: Controls) {
    self.init(access: now.access, pops: Pops())
    var any = false
    var seen = Access()
    for line in text.split(whereSeparator: \.isNewline) {
      guard let (_, on, _, item) = Self.item(line) else { continue }
      any = true
      switch item {
      case .access(let one):
        // The same line twice counts only when both are ticked.
        if on, !seen.contains(one) || access.contains(one) { access.insert(one) } else { access.remove(one) }
        seen.insert(one)
      case .pop(let kind): if on { pops.kinds.insert(kind) }
      case .always: if on { pops.always = true }
      }
    }
    guard any else { return nil }
  }
  /// The same note with its ticks set to this, and every other character as the person left it.
  public func mark(_ text: String) -> String {
    var new = "", rest = text[...]
    // With its own line ends, whichever they are.
    while let end = rest.firstIndex(where: \.isNewline) {
      new += mark(line: rest[..<end]) + String(rest[end])
      rest = rest[rest.index(after: end)...]
    }
    return new + mark(line: rest)
  }
  private func mark(line: Substring) -> String {
    guard let (head, on, tail, item) = Self.item(line) else { return String(line) }
    let wants: Bool
    switch item {
    case .access(let one): wants = access.contains(one)
    case .pop(let kind): wants = pops.kinds.contains(kind)
    case .always: wants = pops.always
    }
    return wants == on ? String(line) : head + (wants ? "x" : " ") + tail
  }
  /// A new note.
  public var note: String {
    let boxes = { (titles: [String]) in titles.map { "- [ ] " + $0 }.joined(separator: "\n") }
    return mark(
      """
      ---
      tags: [swoop]
      ---
      # \(Self.name)

      Tick or untick a line. Swoop follows this note within a few seconds. When you tick something new, it shows you once on the Mac what that opens up, and you press **Turn On**. Unticking works at once.

      ## What Swoop may do

      All six together are Full access, the same as in Swoop’s settings.

      \(boxes(Access.switches.map(\.title)))

      ## Mac pop-ups Swoop presses Allow on

      For every app that asks, a bad one too, and whether or not you asked Swoop for anything. It needs all six lines above.

      \(boxes(Approval.Kind.allCases.map(Self.line) + [Self.always]))

      ## What stays yours

      - **Claude’s own permission questions.** No line here changes that, and adding one does nothing. To answer one from your iPhone, show the Mac’s screen there and tap **Approve** or **Deny**. To be asked less, pick a permission mode in Claude itself.
      - **Mac pop-ups about** Claude, Swoop, Terminal and other apps that run commands or keep passwords.
      - **Administrator passwords, passkeys and opening an app from the internet.** Swoop still does those when you ask it to.

      You can add your own notes anywhere. Keep the words of a line as they are, and keep this note in this folder under this name. Without the note, the Mac pop-ups are off.

      """)
  }
}
