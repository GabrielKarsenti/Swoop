import AppKit
import Policy

/// One switch, shown both in the menu under Controls and in Swoop's window.
@MainActor
struct Setting: Identifiable {
  enum Group: String, CaseIterable, Identifiable {
    case dictation = "Dictation"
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
    let taken = Session.fnTaken
    let phone = phone
    return [
      Setting(
        id: "fn", group: .dictation, title: taken ? "Dictate with Fn (quit Wispr Flow first)" : "Dictate with Fn",
        note: "Hold Fn and talk. Press it twice, or with Space, to keep going.", can: { idle() && !Session.fnTaken },
        isOn: { session.usesFn && !Session.fnTaken }, flip: { session.usesFn.toggle() }),
      plain(
        "words", .dictation, "Show my words while I dictate", "Off, there is only a small wave.", \.showsWords, can: { true },
        then: { [weak self] in self?.pill.sync() }),
      plain("polish", .dictation, "Clean up what I dictate", "Takes out “um” and false starts and adds punctuation, on this Mac.", \.polishes),
      plain(
        "names", .dictation, "Spell names like the screen and learn my fixes", "When you correct a name after dictating, Swoop remembers it.",
        \.learnsNames),
      Setting(
        id: "journal", group: .dictation, title: "Keep my history",
        note: "What you say and what Swoop answers. Off, Swoop only counts. It never leaves this Mac.",
        isOn: { session.records.keepsText }, flip: { session.records.keepsText.toggle() }),
      plain("mic", .voice, "Keep the mic on until I turn it off", "For Swoop opened with the mic button.", \.continuous, can: still),
      plain("macMic", .voice, "Use the Mac’s mic with Bluetooth headphones", "It hears you better than most headphones do.", \.macMic, can: still),
      plain("streaming", .voice, "Stream voice commands", "Simple steps start while you are still talking.", \.streaming),
      Setting(
        id: "mine", group: .voice, title: "Only listen to my voice",
        note: KnownVoice.canTell ? "Leaves out other people and the TV, once Swoop knows how you sound." : "Needs one more model. Run Tools/setup to add it.",
        can: { still() && KnownVoice.canTell }, isOn: { session.known.isOn }, flip: { session.known.isOn.toggle() }),
      plain(
        "approve", .work, "Auto-approve supported actions", "Swoop still asks before steps that are hard to undo.", \.autoApprove,
        then: { [weak self] in self?.updateSetupReport(force: true) }),
      plain("quick", .work, "Quick actions", "Harmless steps run without a review.", \.quick, can: { idle() && !session.autoApprove }),
      plain(
        "claude", .work, "Use my Claude plan for harder requests", "The request and what it needs from the screen go to Claude.", \.thinks,
        can: { idle() && Brain.tool != nil }, then: { session.prepareModels() }),
      plain("yields", .work, "Wait while I use the mouse", "Swoop pauses instead of fighting you for it.", \.yields),
      plain("steps", .work, "Show me each step before doing it", "Points at the button first.", \.showsSteps),
      plain("spotlight", .work, "Open apps with Spotlight", "Off, apps open directly.", \.spotlight),
      plain("finds", .work, "Find answers online", "Swoop may search the web for a question.", \.finds),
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
        id: "phone", group: .mac, title: "Let my iPhone and iPad reach this Mac", note: "Calls, requests and the screen. Only devices you paired get in.",
        can: { phone?.devices.isEmpty == false }, isOn: { phone?.devices.isEmpty == false && phone?.allowed == true }, flip: { phone?.allowed.toggle() }),
      Setting(
        id: "touch", group: .mac, title: "Press this Mac’s screen from my iPhone and iPad", note: "Your own taps, on macOS pop-ups too. Swoop and Claude can’t use it.",
        can: { phone?.devices.isEmpty == false && phone?.allowed == true }, isOn: { phone?.presses == true }, flip: { phone?.presses.toggle() }),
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
