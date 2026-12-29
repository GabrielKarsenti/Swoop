import AppKit
import Policy
import ServiceManagement

/// One switch, shown both in the menu under Controls and in Swoop's window.
@MainActor
struct Setting: Identifiable {
  enum Group: String, CaseIterable, Identifiable {
    case voice = "Voice"
    case work = "Doing things for you"
    case memory = "Memory and learning"
    case mac = "This Mac"
    var id: String { rawValue }
  }
  let id: String
  let group: Group
  let title: String
  /// What it does, for the window. The menu shows only the title.
  let note: String
  var can: () -> Bool = { true }
  let isOn: () -> Bool
  let flip: () -> Void
}

/// How much Swoop does without asking.
enum Reach: String, CaseIterable, Identifiable {
  case careful, standard, full, own
  var id: String { rawValue }
  var title: String {
    switch self {
    case .careful: return "Careful"
    case .standard: return "Standard"
    case .full: return "Full access"
    case .own: return "Your own mix"
    }
  }
}

extension AppDelegate {
  var settings: [Setting] {
    let session = session
    let idle = { [weak self] in self?.asking == true || !session.busy && session.proposal == nil }
    let still = { [weak self] in self?.asking == true || !session.busy && session.proposal == nil && !session.recording }
    func plain(
      _ id: String, _ group: Setting.Group, _ title: String, _ note: String, _ path: ReferenceWritableKeyPath<Session, Bool>,
      can: (() -> Bool)? = nil, then: @escaping () -> Void = {}
    ) -> Setting {
      Setting(id: id, group: group, title: title, note: note, can: can ?? idle, isOn: { session[keyPath: path] }) {
        session[keyPath: path].toggle()
        then()
      }
    }
    let phone = phone
    let desk = desk
    let inbox = inbox
    return [
      plain("polish", .voice, "Clean up what I say to type", "For “type …”. Takes out “um” and false starts and adds punctuation, on this Mac.", \.polishes),
      Setting(
        id: "journal", group: .memory, title: "Keep my history",
        note: "What you say and what Swoop answers. Off, Swoop only counts. It never leaves this Mac.",
        isOn: { session.records.keepsText }, flip: { session.records.keepsText.toggle() }),
      plain("mic", .voice, "Keep the mic on until I turn it off", "For Swoop opened with the mic button.", \.continuous, can: still),
      Setting(
        id: "barWords", group: .mac, title: "Write what Swoop is doing in the menu bar", note: "Next to its icon, which shows the same with a small sign.",
        isOn: { [weak self] in self?.showsBarWords == true }, flip: { [weak self] in self?.showsBarWords.toggle() }),
      plain("macMic", .voice, "Use the Mac’s mic with Bluetooth headphones", "It hears you better than most headphones do.", \.macMic, can: still),
      plain("streaming", .voice, "Stream voice commands", "Simple steps start while you are still talking.", \.streaming),
      Setting(
        id: "mine", group: .voice, title: "Only listen to my voice",
        note: KnownVoice.canTell ? "Leaves out other people and the TV, once Swoop knows how you sound." : "Needs one more model. Run Tools/setup to add it.",
        can: { still() && KnownVoice.canTell }, isOn: { session.known.isOn }, flip: { session.known.isOn.toggle() }),
      plain(
        "approve", .work, "Auto-approve supported actions", FullAccess.isOn ? "With full access, Swoop does everything without asking." : "Swoop still asks before steps that are hard to undo.", \.autoApprove,
        then: { [weak self] in self?.updateSetupReport(force: true) }),
      plain("quick", .work, "Quick actions", "Harmless steps run without a review.", \.quick, can: { idle() && !session.autoApprove }),
      plain(
        "claude", .work, "Use my Claude plan", "Sonnet does everyday requests. Opus writes, answers questions and does the hard ones. The request and what it needs from the screen go to Claude.", \.thinks,
        can: { idle() && ClaudeEngine.tool != nil }, then: { session.prepareModels() }),
      plain(
        "chatGPT", .work, "Use my ChatGPT plan", "Takes over when Claude is off, used up or out of reach. With both off, everything is thought out on this Mac.", \.usesChatGPT,
        can: { idle() && CodexServer.tool != nil }, then: { session.prepareModels() }),
      plain("yields", .work, "Wait while I use the mouse", "Swoop pauses instead of fighting you for it.", \.yields),
      plain("steps", .work, "Show me each step before doing it", "Points at the button first.", \.showsSteps),
      plain("spotlight", .work, "Open apps with Spotlight", "Off, apps open directly.", \.spotlight),
      Setting(
        id: "ask", group: .work, title: "Let Claude and ChatGPT ask Swoop",
        note: "They can hand it a task on this Mac and get back what it finds. Swoop asks you before it sends, deletes, buys or runs anything for them. Any app you run could use this.",
        can: { true }, isOn: { desk?.isOn == true }, flip: { desk?.isOn.toggle() }),
      Setting(
        id: "trust", group: .work, title: "Give Claude and ChatGPT full control",
        note: "They get the same access as you: with Full access, Swoop does what they ask at once and never asks you. They still can’t work in the Claude and ChatGPT apps or change Swoop’s settings.",
        can: { idle() && desk?.isOn == true }, isOn: { desk?.isTrusting == true },
        flip: { [weak self] in
          guard let desk, desk.isTrusting || self?.agreesToTrust() == true else { return }
          desk.isTrusting.toggle()
        }),
      plain("finds", .work, "Find answers online", "Swoop may search the web for a question.", \.finds),
      Setting(
        id: "shared", group: .work, title: "Read what I share from my iPhone",
        note: "Opens each link once and writes a note about it on this Mac. Off, shared things wait.",
        can: { true }, isOn: { inbox.isOn }, flip: { inbox.isOn.toggle() }),
      plain(
        "looks", .memory, "Look at my screen when needed", "A picture of the window in front, only for a request that needs it.", \.looks,
        then: { if session.looks, !session.screen { session.requestScreen() } }),
      Setting(
        id: "sees", group: .memory, title: "Show Claude the window at every step", note: "Better at long tasks. Uses more of your plan.",
        can: { idle() && session.looks }, isOn: { session.sees && session.looks }, flip: { session.sees.toggle() }),
      plain("pictures", .memory, "Remember what my apps look like", "Keeps where buttons are, so it finds them faster.", \.pictures),
      Setting(
        id: "typing", group: .memory, title: "Learn from my typing", note: "Notices words and phrases you use a lot.", can: idle,
        isOn: { session.coach.isOn }, flip: { session.coach.isOn.toggle() }),
      plain(
        "warm", .mac, "Keep models warm for 10 minutes", "Answers come faster and more memory stays in use.", \.keepWarm,
        then: { if session.keepWarm { session.prepareModels() } else { session.unloadModels() } }),
      Setting(
        id: "phone", group: .mac, title: "Let my iPhone and iPad reach this Mac", note: "Talking, requests, news and the screen. Only devices you paired get in.",
        can: { phone?.devices.isEmpty == false }, isOn: { phone?.devices.isEmpty == false && phone?.allowed == true }, flip: { phone?.allowed.toggle() }),
      Setting(
        id: "touch", group: .mac, title: "Press and type on this Mac from my iPhone and iPad",
        note: "Your own taps and keys, on macOS pop-ups too. Swoop and Claude can’t use it, and nothing you type is kept.",
        can: { phone?.devices.isEmpty == false && phone?.allowed == true }, isOn: { phone?.presses == true }, flip: { phone?.presses.toggle() }),
      Setting(
        id: "unlock", group: .mac, title: "Unlock this Mac from my iPhone and iPad",
        note: "You type the Mac’s password there, and Swoop types it on the lock screen. The Mac doesn’t keep it, and Swoop, Claude and ChatGPT can’t use this.",
        can: { phone?.devices.isEmpty == false && phone?.allowed == true }, isOn: { phone?.unlocks == true }, flip: { phone?.unlocks.toggle() }),
      Setting(
        id: "login", group: .mac, title: "Open Swoop when I log in", note: "So it goes on after a restart: what it watches, what it hadn’t finished, and your iPhone and iPad.",
        can: { true }, isOn: { SMAppService.mainApp.status == .enabled },
        flip: {
          let app = SMAppService.mainApp
          if app.status == .enabled { try? app.unregister() } else { try? app.register() }
          if app.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        }),
    ]
  }
  var reachLevel: Reach {
    switch (session.reach, session.autoApprove) {
    case ([], false): return .careful
    case ([], true): return .standard
    case (.full, true): return .full
    default: return .own
    }
  }
  /// Says what is exposed before more is allowed. False when the person said no.
  @discardableResult
  func setReach(_ level: Reach) -> Bool {
    switch level {
    case .careful: return setAccess([], asks: true)
    case .standard: return setAccess([], asks: false)
    case .full: return setAccess(.full, asks: false)
    case .own: return true
    }
  }
}
