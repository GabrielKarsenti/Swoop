import AppKit
import Policy

/// What waits for a yes on this Mac while a phone shows its screen: macOS's own pop-ups, and the questions in Claude's and
/// ChatGPT's windows. The phone shows one at a time with Approve and Deny.
///
/// The person gives the answer with their own finger, one question at a time. `PhoneLink` calls `answer` for that and nothing
/// else does: no request, no standing yes and no line in the controls note. That is why Claude's questions may be here, and
/// nowhere in `Overseer`.
@MainActor
final class ScreenAsks {
  enum Place: CaseIterable { case mac, claude, chatgpt }
  /// A check looks at its own stand-ins.
  var bundles: [Place: String] = [.mac: Asking.asker, .claude: "com.anthropic.claudefordesktop", .chatgpt: "com.openai.codex"]
  var only: [Place: pid_t] = [:]
  private var now: (ask: ScreenAsk, place: Place, question: Approval.Question)?
  /// The last one answered here. It may take a moment to go away.
  private var done: (question: Approval.Question, until: Double)?
  private var loop: Task<Void, Never>?

  /// Looks until `stop`, as long as `may` says so, and tells each time something else waits, or nothing does anymore.
  func start(may: @escaping @MainActor () -> Bool, tell: @escaping @MainActor (ScreenAsk?) -> Void) {
    stop()
    loop = Task { [weak self] in
      var told: ScreenAsk??
      while !Task.isCancelled {
        guard let self else { return }
        await self.look(may())
        if Task.isCancelled { return }
        if told != .some(self.now?.ask) {
          told = .some(self.now?.ask)
          tell(self.now?.ask)
        }
        try? await Task.sleep(for: .milliseconds(900))
      }
    }
  }
  func stop() {
    loop?.cancel()
    (loop, now, done) = (nil, nil, nil)
  }
  private func look(_ may: Bool) async {
    guard may else { return now = nil }
    let time = ProcessInfo.processInfo.systemUptime
    if let old = done, old.until < time { done = nil }
    var first: (ScreenAsk, Place, Approval.Question)?
    // macOS stands in front of everything else.
    search: for place in Place.allCases {
      for found in await find(place) {
        let question = found.question
        // The same one keeps its ID, so a finger on its way still means it.
        if let now, now.place == place, now.question == question { return }
        if first == nil, done?.question != question, let ask = ScreenAsk(question, from: Self.name(place)) { first = (ask, place, question) }
      }
      if Task.isCancelled { return }
      if first != nil { break search }
    }
    now = first
  }
  private static func name(_ place: Place) -> String {
    switch place {
    case .mac: return "macOS"
    case .claude: return "Claude"
    case .chatgpt: return "ChatGPT"
    }
  }
  private func find(_ place: Place) async -> [Asking.Found] {
    let (bundle, only) = (bundles[place] ?? "", only[place])
    return await Task.detached(priority: .userInitiated) {
      switch place {
      case .mac: return Asking.mac(bundle)
      case .claude: return Asking.claude(bundle, only: only)
      case .chatgpt: return Asking.chatGPT(bundle, only: only).found
      }
    }.value
  }
  /// Presses the button the person means, if the very question they saw is still there. Otherwise it says why not.
  func answer(_ id: UUID, _ yes: Bool) async -> String? {
    guard let now, now.ask.id == id else { return "That question isn’t there anymore, so nothing was pressed." }
    // Whatever comes of it, what is still there afterwards is shown anew.
    defer { if self.now?.ask.id == id { self.now = nil } }
    // Read again, since something else may stand in its place by now.
    guard let found = await find(now.place).first(where: { $0.question == now.question }), let answers = Approval.answers(found.question) else {
      return "That question changed, so nothing was pressed."
    }
    guard Asking.press(yes ? answers.yes : answers.no, of: found) else { return "That button can’t be pressed from here. Press it on the picture." }
    done = (now.question, ProcessInfo.processInfo.systemUptime + 4)
    return nil
  }
}

extension PhoneLink {
  /// Only while the phone shows the screen and may press there.
  func ask(_ guest: Guest) {
    guest.asks.start(
      may: { [weak self] in self?.presses == true && !AppDelegate.locked && AXIsProcessTrusted() },
      tell: { [weak guest] in guest?.send(.asks($0)) })
  }
  /// The person's own finger on Approve or Deny.
  func decide(_ id: UUID, _ yes: Bool, _ guest: Guest) {
    guard guest.cast?.display != nil, mayTouch(guest) else { return }
    after(guest) { if let why = await guest.asks.answer(id, yes) { guest.send(.unpressed(why)) } }
  }
}
