import AVFoundation
import Observation
import UIKit

/// One thing that was asked, and what came of it.
struct Turn: Identifiable, Equatable {
  let id = UUID()
  var request: String
  /// The same without “um” and the like, once the Mac has it.
  var clean = ""
  var answer = ""
  var status = ""
  var isBusy = false
  var hasFailed = false
}

/// The paired Mac: the connection, talking to it and what Swoop is doing there.
@MainActor
@Observable
final class Mac {
  static let shared = Mac()
  /// How the Mac knows this iPhone or iPad.
  private static let device = Device(id: UIDevice.current.identifierForVendor?.uuidString ?? "", name: UIDevice.current.name)
  enum Phase: Equatable { case unpaired, looking, connected, asleep, trouble(String) }
  /// Off, the microphone about to open, open, or closed again until the Mac has answered.
  enum Voice: Equatable { case off, opening, listening, answering }

  private(set) var phase = Phase.unpaired
  private(set) var name = ""
  // What Swoop is doing, piece by piece, so a view only follows what it shows.
  private(set) var question: Question?
  private(set) var isBusy = false
  private(set) var isLocked = false
  /// Next to what it was asked, such as keeping an eye on something.
  private(set) var doing = Doing.idle
  private(set) var line = ""
  /// What to suggest before anything was asked, from what they work on.
  private(set) var ideas = [Idea]()
  @ObservationIgnored private var state = MacState()
  @ObservationIgnored private var isFirst = true
  private(set) var turns = [Turn]()
  private(set) var voice = Voice.off
  /// Something else has the microphone, such as a phone call.
  private(set) var isPaused = false
  private(set) var displays = [Welcome.Display]()
  /// Said once, at the top, and gone when it is tapped.
  var notice: String?
  /// The password card, while it is open.
  private(set) var password: PasswordEntry?
  /// Swoop on the Mac is new enough for it.
  private(set) var takesPasswords = false
  private(set) var takesKeys = false
  private(set) var takesFingers = false
  private(set) var takesCare = false
  private(set) var isAwake = false
  /// About the Mac itself, while that page is open.
  private(set) var care: MacCare?
  private(set) var chats: (search: String, lines: [ChatLine])?
  private(set) var chat: ChatPage?
  /// Swoop on the Mac has all of Noctal in it.
  private(set) var tellsUsage = false
  private(set) var usage: UsageReport?
  /// Swoop on the Mac also tells all that was ever used, and opens chats there.
  private(set) var tellsHistory = false
  private(set) var history: UsageHistory?
  private(set) var isReadingHistory = false
  /// What chats with Codex cost, by their ID.
  private(set) var costs = [String: ChatCost]()
  private(set) var sending: Sending?
  @ObservationIgnored private var exporting: Task<Void, Never>?
  @ObservationIgnored private var exported: ExportState?
  @ObservationIgnored private var apps: [NoctalSetup.App]?
  /// An export on its way to the Mac.
  struct Sending: Equatable {
    var size = 0
    var got = 0
    /// How many chats the Mac found in it.
    var chats: Int?
    var problem: String?
    var isOver: Bool { chats != nil || problem != nil }
  }
  /// From the last time that page was open, for when the Mac can’t be reached.
  private(set) var last = LastSeen.load()
  /// Swoop on the Mac can be asked by widgets and tells what is new.
  private(set) var tellsGlance = false
  /// Where a widget or a notification leads to. The page that is it takes it away.
  var goes: Place?
  /// Made-up data, to look around before a Mac is paired.
  private(set) var isExample = false
  let screen = ScreenFeed()

  var speaksAnswers = UserDefaults.standard.object(forKey: "aloud") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(speaksAnswers, forKey: "aloud")
      wire?.send(.aloud(speaksAnswers))
    }
  }
  /// The names of chats, which others could read over their shoulder.
  var showsTitles = Shelf.showsTitles {
    didSet { Shelf.showsTitles = showsTitles }
  }
  var display: UInt32? {
    didSet { if display != oldValue, screen.phase != .off { showScreen() } }
  }

  @ObservationIgnored private var pairing: Pairing?
  /// The pairing came from a code and isn’t kept yet.
  @ObservationIgnored private var isCode = false
  @ObservationIgnored private var wire: Wire?
  @ObservationIgnored private var link: Task<Void, Never>?
  @ObservationIgnored private let audio = VoiceAudio()
  /// What they said this turn, for a Mac that isn't there yet or was lost in between.
  @ObservationIgnored private var spoken = [Data]()
  /// The Mac doesn't have all of this turn yet.
  @ObservationIgnored private var isUnsent = false
  /// Something came of what they said.
  @ObservationIgnored private var isHeard = false
  @ObservationIgnored private var finishing: Task<Void, Never>?
  @ObservationIgnored private var settling: Task<Void, Never>?
  @ObservationIgnored private var patience: Task<Void, Never>?
  @ObservationIgnored private var isActive = false
  /// An answer that came while the app was open and wasn't read out yet.
  @ObservationIgnored private var unread: (news: News, at: Date)?
  @ObservationIgnored private var isCaring = false
  /// Keeps the app running for a moment after they left it.
  @ObservationIgnored private var lingering = UIBackgroundTaskIdentifier.invalid
  /// The Mac was just told to sleep.
  @ObservationIgnored private var sleeping: Task<Void, Never>?
  @ObservationIgnored private var skipsSaved = false
  /// How the Mac is, for what the person sees outside the app.
  @ObservationIgnored private var glimpse: Glance?
  @ObservationIgnored private var toldLast: Glance?
  @ObservationIgnored private var telling: Task<Void, Never>?
  @ObservationIgnored private var busySince = Date.now
  @ObservationIgnored private let keeper = Keeper()

  private init() {
    Keychain.share()
    pairing = Keychain.load()
    name = pairing?.mac ?? ""
    if pairing != nil { phase = .looking }
    screen.onNotice = { [weak self] in self?.notice = $0 }
    audio.onSound = { [weak self] data in Task { @MainActor in self?.take(data) } }
    audio.onPause = { [weak self] on in Task { @MainActor in self?.isPaused = on } }
    audio.onPlayed = { [weak self] in Task { @MainActor in self?.played() } }
    keeper.onEnd = { [weak self] in self?.rest() }
  }

  var isConnected: Bool { phase == .connected }
  /// They pressed to talk, and Swoop only listens until they press again.
  var isListening: Bool { voice == .opening || voice == .listening }
  /// Pieces of an answer that are still to be said.
  private var saying = 0
  var isSpeaking: Bool { saying > 0 }

  // MARK: Pairing

  /// Reads a code from a link or pasted text.
  func pair(_ text: String) {
    guard let new = Pairing(link: text) else {
      notice = String(localized: "That isn’t a code from Swoop on your Mac.")
      return
    }
    notice = nil
    if isExample { showExample(false) }
    // It may be another Mac.
    last = nil
    LastSeen.forget()
    forgetOutside()
    closeVoice()
    screen.stop()
    (pairing, name, isCode) = (new, new.mac, true)
    connect()
  }
  private static let badCode = String(localized: "That code was used already or is too old. Click Pair on your Mac for a new one.")
  /// The code was no good. Back to what worked before, if anything did.
  private func dropCode() {
    isCode = false
    pairing = Keychain.load()
    name = pairing?.mac ?? ""
    notice = Self.badCode
    phase = .unpaired
    link = nil
    if pairing != nil { connect() }
  }
  func forget() {
    closeVoice()
    screen.stop()
    // Before anything closes the connection, so the Mac forgets this device too.
    wire?.send(.unpair)
    wire?.close(after: true)
    wire = nil
    link?.cancel()
    link = nil
    Keychain.save(nil)
    MacPassword.save(nil)
    sleeping?.cancel()
    (pairing, name, turns, phase, displays) = (nil, "", [], .unpaired, [])
    (care, chats, chat, usage, last, takesCare, tellsUsage) = (nil, nil, nil, nil, nil, false, false)
    forgetHistory()
    tellsHistory = false
    LastSeen.forget()
    forgetOutside()
    show(MacState())
  }

  // MARK: The connection

  /// The app came to the front, or went away.
  func isOnScreen(_ on: Bool) {
    guard on != isActive else { return }
    isActive = on
    if on {
      stopLingering()
      keeper.finish()
      if isListening { audio.resume() }
      settle()
      Activities.shared.comeBack()
      Task { await Herald.clear() }
      // A Mac that was put to sleep from here stays asleep until the person wants it back.
      if link == nil, phase != .asleep { connect() }
    } else {
      // They left as the answer came, before Swoop could say it.
      if let unread, unread.at.timeIntervalSinceNow > -5 { Task { await Herald.tell(unread.news) } }
      unread = nil
      // Sharing ends here. Only the button starts it again.
      screen.stop()
      last?.save()
      // A password on its way still arrives. Otherwise its card closes, as it does with the connection.
      if password?.isSending != true { leavePassword() }
      if isListening { forget(after: 600) } else { linger() }
      Refresh.plan()
      Remote.refresh()
    }
  }
  /// The app is about to go. What Swoop works on stays in sight.
  func isLeaving() {
    guard isActive, !isListening, isConnected, var glimpse else { return }
    glimpse.state = state
    guard glimpse.works else { return }
    Activities.shared.leave(glimpse, since: busySince)
    keeper.start(name)
  }
  /// Nothing keeps the app running any more.
  private func rest() {
    // Behind a question from iOS, or while Siri opens it, the app isn't active either.
    guard UIApplication.shared.applicationState == .background else { return }
    if !isActive, !isListening, !isSpeaking, !keeper.isRunning, lingering == .invalid { disconnect() }
  }
  /// What was just asked still reaches the Mac and its news still comes in, for as long as iOS lets the app run,
  /// about half a minute. The Mac goes on with it either way.
  private func linger() {
    guard lingering == .invalid, link != nil else { return }
    lingering = UIApplication.shared.beginBackgroundTask(withName: "Mac") { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.stopLingering()
        self.rest()
      }
    }
    rest()
  }
  private func stopLingering() {
    guard lingering != .invalid else { return }
    UIApplication.shared.endBackgroundTask(lingering)
    lingering = .invalid
  }
  private func disconnect() {
    closeVoice()
    Activities.shared.lose()
    keeper.finish(false)
    (glimpse, toldLast) = (nil, nil)
    link?.cancel()
    link = nil
    wire?.close()
    wire = nil
    password = nil
    if pairing != nil, phase != .asleep { phase = .looking }
  }
  func connect() {
    guard pairing != nil else { return }
    sleeping?.cancel()
    sleeping = nil
    link?.cancel()
    wire?.close()
    wire = nil
    phase = .looking
    link = Task { [weak self] in
      var tries = 0
      while !Task.isCancelled, let pairing = self?.pairing {
        let start = ContinuousClock.now
        do {
          let (wire, welcome) = try await Wire.connect(pairing, .talk, as: Self.device)
          tries = 0
          try await self?.talk(wire, welcome, with: pairing)
        } catch {
          guard !Task.isCancelled, let self else { return }
          self.wire = nil
          self.password = nil
          if self.sleeping != nil {
            // It went to sleep sooner than expected. Looking for it would wake it up again.
            self.sleeping?.cancel()
            self.sleeping = nil
            self.screen.stop()
            self.phase = .asleep
            self.link = nil
            return
          }
          if self.isCode, (error as? Wire.Failure)?.isRefusal == true { return self.dropCode() }
          tries += 1
          if self.voice == .answering, self.patience == nil { self.wait() }
          // One lost connection isn't worth a message yet.
          let isSure = tries > 1 || .now - start > .seconds(5) || (error as? Wire.Failure)?.isRefusal ?? true
          self.phase = isSure ? .trouble(error.localizedDescription) : .looking
          try? await Task.sleep(for: .seconds(min(5, Double(tries))))
        }
      }
    }
  }
  private func talk(_ wire: Wire, _ welcome: Welcome, with used: Pairing) async throws {
    guard welcome.version == Link.version else { throw Trouble(String(localized: "Update Swoop on your Mac and on this device.")) }
    // After a code, the real secret. Otherwise the same one, with the Mac's newest addresses.
    var kept = welcome.renewed ?? used
    (kept.mac, kept.hosts, kept.port, kept.wakes) = (welcome.mac, welcome.hosts, welcome.port, welcome.wakes ?? used.wakes)
    if kept != used || welcome.renewed != nil {
      guard Keychain.save(kept) else { throw Trouble(String(localized: "This device couldn’t save the pairing.")) }
      pairing = kept
      // It may be another Mac now, and that one must never get this password.
      if welcome.renewed != nil { MacPassword.save(nil) }
    }
    isCode = false
    if welcome.renewed != nil { wire.send(.kept) }
    self.wire = wire
    isFirst = turns.isEmpty
    (name, displays) = (welcome.mac, welcome.displays)
    (takesPasswords, takesKeys, takesFingers) = (welcome.takesPasswords == true, welcome.takesKeys == true, welcome.takesFingers == true)
    (takesCare, tellsUsage) = (welcome.takesCare == true, welcome.tellsUsage == true)
    tellsHistory = welcome.tellsHistory == true
    tellsGlance = welcome.glances == true
    (Shelf.glances, Shelf.device) = (tellsGlance, Self.device)
    phase = .connected
    if tellsGlance {
      (glimpse, toldLast) = (nil, nil)
      wire.send(.glance(true))
      if isActive { Task { await Herald.ask() } }
    }
    if isCaring { follow(true) }
    if notice != Self.badCode { notice = nil }
    stopWaiting()
    wire.send(.aloud(speaksAnswers))
    if voice != .off { sendTurn() }
    try await withTaskCancellationHandler {
      for try await packet in wire.packets { receive(packet) }
    } onCancel: {
      wire.close()
    }
    throw Wire.Failure.closed
  }
  private func receive(_ packet: Packet) {
    if let sound = Sound.speech(packet) {
      // Never while they talk. Away from the app, a notification has the answer.
      guard voice == .answering, isActive || isSpeaking else { return }
      unread = nil
      saying += 1
      settling?.cancel()
      audio.play(sound.pcm, rate: sound.rate)
      return
    }
    switch packet.fromMac {
    case .state(let new): show(new)
    case .hush: audio.hush()
    case .ended(let why):
      if !why.isEmpty { notice = why }
      closeVoice()
    // Presses and the questions on the screen go with the picture.
    case .unpressed, .holding, .asks: break
    case .trouble(let text):
      notice = text
      // It said why it can't sleep.
      sleeping?.cancel()
      sleeping = nil
    case .care(let new):
      care = new
      remember()
    case .chats(let search, let lines): chats = (search, lines)
    case .chat(let page): chat = page
    case .history(let new):
      history = new
      if new.isOld != true { isReadingHistory = false }
    case .cost(let new): costs[new.id] = new
    case .apps(let new): apps = new
    case .export(let new): exported = new
    case .usage(let new):
      usage = new
      remember()
    case .glance(let new):
      // A button outside the app can have a newer one already.
      if let glimpse, glimpse.at > new.at { break }
      glimpse = new
      tellNews()
    case .passwordBox(let box):
      isHeard = true
      notice = nil
      let entry = PasswordEntry(box)
      password = entry
      if box.unlocks == true { Task { await fillSaved(entry) } }
    case .passwordSaid(let id, let edits):
      isHeard = true
      guard let entry = password, entry.box.id == id, !entry.isSending else { break }
      for edit in edits where entry.draft.apply(edit) { typePassword() }
    case .passwordOver(let id, let why):
      if let entry = password, entry.box.id == id {
        if entry.box.unlocks == true, entry.isSending {
          // One that didn't work isn't tried again by itself. The person types it, and that one is kept instead.
          skipsSaved = !why.isEmpty
          if why.isEmpty, !entry.isSaved { MacPassword.save(entry.toSave) }
        }
        entry.toSave = nil
        password = nil
      }
      if !why.isEmpty { notice = why }
    case .welcome, nil: break
    }
  }
  private func show(_ new: MacState) {
    let old = state
    state = new
    if new.busy, !old.busy { busySince = .now }
    if voice == .answering, !isUnsent, (new.busy, new.request, new.question) != (old.busy, old.request, old.question) { isHeard = true }
    defer {
      tellNews()
      settle()
    }
    (question, isBusy, isLocked) = (new.question, new.busy, new.locked)
    isAwake = new.awake == true
    if let found = new.ideas, found != ideas { ideas = found }
    // A Mac with an older Swoop only says whether it works.
    (doing, line) = (new.doing.flatMap(Doing.init) ?? (new.question != nil ? .asking : new.busy ? .working : .idle), new.line ?? "")
    // The first news after connecting is about something from before, unless it is still going on.
    let isOld = isFirst && !new.busy && new.question == nil
    isFirst = false
    guard !new.request.isEmpty, !isOld else { return }
    // The next request began at once, so the one before is over.
    if new.request != old.request, let n = turns.indices.last, turns[n].isBusy { turns[n].isBusy = false }
    if turns.isEmpty || new.request != old.request || new.busy && !old.busy && !turns.last!.isBusy {
      turns.append(Turn(request: new.request))
      if turns.count > 40 { turns.removeFirst() }
    }
    if let clean = new.clean, let n = turns.indices.last, turns[n].request == new.request, turns[n].clean != clean { turns[n].clean = clean }
    // The Mac clears its bar after a while. What it said stays here.
    guard var turn = turns.last, turn.isBusy || new.busy || old.question != nil || !new.answer.isEmpty || new.failed else { return }
    (turn.answer, turn.status, turn.isBusy, turn.hasFailed) = (new.answer, new.status, new.busy, new.failed)
    if turn != turns.last { turns[turns.count - 1] = turn }
  }

  /// For the widgets, the Live Activities and the notifications.
  private func tellNews() {
    guard var new = glimpse else { return }
    (new.at, new.state) = (.now, state)
    (new.state.heard, new.state.ideas) = ("", nil)
    Activities.shared.take(new, isLive: true)
    // Every word of an answer is a new state, and none of them is news.
    guard !new.bare.isSame(as: toldLast) else { return }
    let isSeen = toldLast.map { $0.rule == new.rule && $0.isCharging == new.isCharging && $0.jobs.map(\.state) == new.bare.jobs.map(\.state) } ?? false
    if isActive, voice == .answering, let news = News.between(toldLast, new, names: false).first(where: { $0.kind == .request }) { unread = (news, .now) }
    toldLast = new.bare
    Shelf.save(new)
    if !isSeen { Remote.refresh() }
    let (before, sees, hears) = (telling, isActive, isSpeaking)
    telling = Task {
      await before?.value
      // Swoop is saying it.
      await Herald.take(new) { sees && ($0.kind == .question || $0.kind == .request) || hears && $0.kind == .request }
      await Activities.shared.settle()
      if !new.works, !isActive { keeper.finish() }
      rest()
    }
  }
  /// A widget, a control or a notification changed something, and this is how it is since.
  func saw(_ new: Glance) {
    guard tellsGlance, glimpse.map({ $0.at < new.at }) ?? true else { return }
    (glimpse, toldLast) = (new, new.bare)
  }
  private func forgetOutside() {
    (glimpse, toldLast, tellsGlance) = (nil, nil, false)
    keeper.finish(false)
    Shelf.forget()
    Herald.forget()
    Activities.shared.endAll()
    Remote.refresh()
  }

  /// Shows what this can do before a Mac is paired.
  func showExample(_ on: Bool) {
    isExample = on
    (tellsUsage, tellsHistory) = (on, on)
    forgetHistory()
    (care, usage) = on ? (Example.care, Example.usage) : (nil, nil)
    chats = on ? ("", Example.lines) : nil
    chat = nil
  }

  // MARK: What the person does

  func say(_ text: String) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    guard let wire else {
      notice = Wire.Failure.unreachable.localizedDescription
      return
    }
    wire.send(.say(text))
  }
  func stop() {
    wire?.send(.stop)
    audio.hush()
  }
  func answer(_ question: Question, _ yes: Bool) { wire?.send(.answer(question.id, yes)) }

  /// Asks the Mac which password box is in front. The card opens when there is one.
  func askPassword() {
    guard let wire else { return notice = Wire.Failure.unreachable.localizedDescription }
    notice = nil
    wire.send(.askPassword)
  }
  /// Sends it once and forgets it here, whatever comes of it.
  func typePassword() {
    guard let wire, let entry = password, !entry.isSending, !entry.draft.text.isEmpty else { return }
    entry.isSending = true
    if entry.box.unlocks == true, entry.saves { entry.toSave = entry.draft.text }
    wire.send(.password(entry.box.id, entry.draft.text))
    entry.draft = PasswordDraft()
  }
  func leavePassword() {
    guard let entry = password else { return }
    wire?.send(.leavePassword(entry.box.id))
    password = nil
  }

  /// The Mac's own password, if the person let this device keep it. Face ID or Touch ID comes first.
  private func fillSaved(_ entry: PasswordEntry) async {
    guard !skipsSaved, MacPassword.isThere, let text = await MacPassword.load(for: name), password === entry, !entry.isSending, entry.draft.text.isEmpty else { return }
    entry.isSaved = true
    entry.draft.text = text
    typePassword()
  }

  // MARK: The Mac itself

  func follow(_ on: Bool) {
    isCaring = on
    wire?.send(.care(on))
    if tellsUsage { wire?.send(.usage(on)) }
    guard !on else { return }
    last?.save()
    (care, chats, chat, usage) = (nil, nil, nil, nil)
  }
  private func remember() {
    var new = last ?? LastSeen()
    new.at = .now
    if let care { new.care = care }
    if let usage { new.usage = usage }
    last = new
  }
  /// Reads the limits again. Comes back once they are here.
  func checkUsage() async {
    guard let wire, tellsUsage else { return }
    let before = usage?.at
    wire.send(.checkUsage)
    for _ in 0..<24 {
      try? await Task.sleep(for: .milliseconds(500))
      if Task.isCancelled || usage?.isChecking == false && usage?.at != before { return }
    }
  }
  /// What a chat is called here.
  func title(_ title: String, _ plan: AwakeRule.Plan) -> String { showsTitles && !title.isEmpty ? title : String(localized: "A chat with \(plan.title)") }
  func keepAwake(_ rule: AwakeRule?) {
    care?.rule = rule
    wire?.send(.awake(rule))
  }
  func flip(_ id: String, _ on: Bool) {
    if let n = care?.switches.firstIndex(where: { $0.id == id }) { care?.switches[n].isOn = on }
    wire?.send(.flip(id, on))
  }
  func setLevels(saver: Int, floor: Int) {
    care?.saver = saver
    care?.floor = floor
    wire?.send(.floors(saver: saver, floor: floor))
  }
  func tellNoctal(_ wish: NoctalWish) {
    wire?.send(.noctal(wish))
    guard isExample else { return }
    switch wish {
    case .on: care?.noctal?.isOn = true
    case .off:
      care?.noctal?.isOn = false
      care?.noctal?.lines = nil
    case .rule(_, let new): care?.noctal?.rule = new
    case .options(_, let new): care?.noctal?.setup?.settings = new
    case .relaunch: care?.noctal?.throttled = nil
    case .logo(let percent): care?.noctal?.logo = care?.noctal?.logo.map { NoctalLogo(percent: percent ?? $0.percent, follows: percent == nil) }
    case .open, .quit, .hotspot: break
    }
  }
  func lock() { wire?.send(.lock) }
  /// The Mac says so within a moment if it can't. Otherwise this stops looking for it, which would wake it up again.
  func sleep() {
    guard let wire else { return }
    notice = nil
    closeVoice()
    wire.send(.sleep)
    sleeping?.cancel()
    sleeping = Task {
      try? await Task.sleep(for: .seconds(4))
      guard !Task.isCancelled else { return }
      sleeping = nil
      phase = .asleep
      screen.stop()
      disconnect()
    }
  }
  func findChats(_ search: String) {
    if isExample { return chats = (search, Example.lines.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) }
    wire?.send(.chats(search))
  }
  func openChat(_ id: String, summarized: Bool = false) {
    if isExample { return chat = Example.page(id, isNew: summarized) }
    if chat?.id != id { chat = nil }
    wire?.send(.chat(id, summarized: summarized))
  }

  // MARK: All that was used

  private func forgetHistory() {
    exporting?.cancel()
    (history, costs, sending, apps, isReadingHistory) = (nil, [:], nil, nil, false)
  }
  /// Asks for it again. Comes back once it is here.
  func readHistory() async {
    if isExample { return history = Example.history }
    guard let wire, tellsHistory, !isReadingHistory else { return }
    isReadingHistory = true
    wire.send(.history)
    // The first time in a long while, the Mac reads months of chats.
    for _ in 0..<600 where isReadingHistory && self.wire === wire && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
    if isReadingHistory, history == nil {
      var none = UsageHistory()
      none.problem = String(localized: "Your Mac didn’t answer. Try again.")
      history = none
    }
    isReadingHistory = false
  }
  func askCost(_ chat: String) {
    if isExample { return costs[chat] = ChatCost(id: chat, estimated: 3.42, credits: 85.5) }
    wire?.send(.cost(chat))
  }
  /// The apps on the Mac, to choose from.
  func findApps() async -> [NoctalSetup.App] {
    if isExample { return Example.apps }
    guard let wire, tellsHistory else { return [] }
    if let apps { return apps }
    wire.send(.apps)
    for _ in 0..<100 where apps == nil && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
    return apps ?? []
  }
  /// Opens the chat on the Mac, or the folder it works in. It says so if it can't.
  func show(_ chat: String, folder: Bool = false) { wire?.send(.show(chat: chat, folder: folder)) }

  func sendExport(_ file: URL, _ plan: AwakeRule.Plan) {
    guard let wire, sending?.isOver ?? true else { return }
    sending = Sending(size: 1)
    exporting = Task {
      // It belongs to the Files app.
      let isOpen = file.startAccessingSecurityScopedResource()
      defer { if isOpen { file.stopAccessingSecurityScopedResource() } }
      do { try await send(file, plan, wire) } catch is CancellationError { sending = nil } catch { sending?.problem = error.localizedDescription }
    }
  }
  func stopExport() {
    exporting?.cancel()
    sending = nil
  }
  private func send(_ file: URL, _ plan: AwakeRule.Plan, _ wire: Wire) async throws {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let (id, size) = (UUID(), Int(try handle.seekToEnd()))
    try handle.seek(toOffset: 0)
    guard size > 0 else { throw Trouble(String(localized: "This file is empty.")) }
    guard size <= ExportPart.limit else { throw Trouble(String(localized: "This file is too large to send from here.")) }
    sending = Sending(size: size)
    var start = 0
    while start < size {
      guard let data = try handle.read(upToCount: ExportPart.length), !data.isEmpty else { throw Trouble(String(localized: "This file couldn’t be read to its end.")) }
      exported = nil
      wire.send(.export(ExportPart(id: id, plan: plan, isZip: file.pathExtension.lowercased() == "zip", start: start, size: size, data: data)))
      start += data.count
      // After the last part, the Mac reads all of it.
      let patience = Date.now.addingTimeInterval(start < size ? 60 : 900)
      while exported?.id != id, self.wire === wire, .now < patience { try await Task.sleep(for: .milliseconds(10)) }
      guard let answer = exported, answer.id == id else { throw Trouble(String(localized: "The connection to your Mac broke off. Try again.")) }
      if let problem = answer.problem { throw Trouble(problem) }
      sending?.got = answer.got
      guard start < size || answer.chats != nil else { throw Trouble(String(localized: "Your Mac couldn’t read this export.")) }
      sending?.chats = answer.chats
    }
    // The new chats are in the list, too.
    findChats("")
  }

  /// The person pressed Show Mac Screen. Nothing else may start it: not the voice button, not opening the app,
  /// not turning the phone and not coming back to it.
  func showScreen() {
    guard let pairing, isConnected else { return }
    screen.start(pairing, as: Self.device, display: display)
  }
  func hideScreen() { screen.stop() }

  // MARK: Talking

  /// The voice button. From here on Swoop only listens: a pause sends nothing, and it says nothing in between.
  func startTalking() {
    guard !isListening, pairing != nil else { return }
    Task {
      guard await AVAudioApplication.requestRecordPermission() else {
        notice = String(localized: "Turn on the microphone for Swoop in Settings to talk to your Mac.")
        return
      }
      guard !isListening else { return }
      notice = nil
      settling?.cancel()
      stopWaiting()
      audio.hush()
      if let finishing {
        // Pressed again before the last word was sent: it goes on.
        finishing.cancel()
        self.finishing = nil
        voice = .listening
        return
      }
      voice = .opening
      // What the Mac never got goes out together with this.
      if !isUnsent { spoken = [] }
      (isUnsent, isHeard) = (true, false)
      if link == nil { connect() }
      sendTurn()
      do {
        try await audio.listen()
        if voice == .opening { voice = .listening }
      } catch {
        guard isListening else { return }
        notice = error.localizedDescription
        closeVoice()
      }
    }
  }
  /// Send Now. Only this lets Swoop act on what they said.
  func sendNow() {
    guard isListening else { return }
    voice = .answering
    // The end of the last word is still in the microphone.
    finishing = Task {
      try? await Task.sleep(for: .milliseconds(300))
      guard !Task.isCancelled else { return }
      finishing = nil
      audio.close()
      if isConnected, wire != nil { endTurn() } else { wait() }
    }
  }
  /// Nothing of it is sent.
  func stopTalking() { if isListening { closeVoice() } }

  private func take(_ sound: Data) {
    guard isListening || finishing != nil else { return }
    spoken.append(sound)
    // A Mac that comes back after a long time gets the last twenty minutes.
    if spoken.count > 12_000 { spoken.removeFirst(spoken.count - 12_000) }
    wire?.send(Packet(.microphone, sound))
  }
  /// Opens the line, with all that was said before it was there.
  private func sendTurn() {
    guard let wire else { return }
    wire.send(.call(true))
    wire.send(.talk(isUnsent))
    guard isUnsent else { return }
    for piece in spoken { wire.send(Packet(.microphone, piece)) }
    if voice == .answering, finishing == nil { endTurn() }
  }
  private func endTurn() {
    wire?.send(.talk(false))
    (isUnsent, spoken) = (false, [])
    settle()
  }
  /// The line stays open until the Mac has done and said all of it, and a little longer for what comes late.
  private func settle() {
    settling?.cancel()
    settling = nil
    guard voice == .answering, !isUnsent, finishing == nil, !isBusy, question == nil, !isSpeaking, state.heard.isEmpty else { return }
    settling = Task {
      try? await Task.sleep(for: .seconds(8))
      guard !Task.isCancelled else { return }
      if !isHeard, notice == nil { notice = String(localized: "Your Mac didn’t hear anything to do.") }
      closeVoice()
    }
  }
  /// They talk on in another app or with the screen locked, but nobody leaves a microphone open for long.
  private func forget(after seconds: Double) {
    settling?.cancel()
    settling = Task {
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled, isListening, !isActive else { return }
      notice = String(localized: "Swoop stopped listening after ten minutes in the background. Nothing was sent.")
      closeVoice()
    }
  }
  private func played() {
    saying = max(0, saying - 1)
    guard !isSpeaking else { return }
    settle()
    Task {
      try? await Task.sleep(for: .seconds(1.5))
      guard voice == .answering, !isSpeaking, finishing == nil else { return }
      audio.close()
      rest()
    }
  }
  /// They pressed Send Now and the Mac isn't there.
  private func wait() {
    stopWaiting()
    patience = Task {
      try? await Task.sleep(for: .seconds(30))
      guard !Task.isCancelled else { return }
      if notice == nil, !isUnsent { notice = Wire.Failure.unreachable.localizedDescription }
      closeVoice()
    }
  }
  private func stopWaiting() {
    patience?.cancel()
    patience = nil
  }
  private func closeVoice() {
    guard voice != .off else { return }
    if voice == .answering, isUnsent, notice == nil { notice = String(localized: "Your Mac can’t be reached, so it didn’t get what you said.") }
    stopWaiting()
    for task in [finishing, settling] { task?.cancel() }
    (finishing, settling) = (nil, nil)
    (voice, isPaused, isUnsent, spoken, saying) = (.off, false, false, [], 0)
    audio.close()
    wire?.send(.call(false))
    rest()
  }
}

#if DEBUG && targetEnvironment(simulator)
  extension Mac {
    /// Made-up news, to look at every screen in the simulator without a Mac. Only `SWOOP_TEST_LOOK` asks for it.
    func pretend(_ look: String) {
      // A Mac this simulator knows would answer in between. Its pairing stays where it is kept.
      link?.cancel()
      sleeping?.cancel()
      wire?.close()
      (pairing, link, wire, sleeping) = (nil, nil, nil, nil)
      if look == "pair" { return (name, turns, phase) = ("", [], .unpaired) }
      (name, phase, takesCare) = ("Studio Mac", .connected, true)
      let day = Turn(request: "What’s on my calendar today?", answer: "Two things. **Lunch with Sam** at 12:30, and **Physics review** at 4:00 in the library.", status: "Done")
      let open = Turn(request: "Open my newest download", answer: "", status: "Opened Reading list.pdf")
      switch look {
      case "ideas":
        ideas = [
          Idea(symbol: "clock.arrow.circlepath", text: "Open “Plan the spring garden” in Claude and tell me where it stands"),
          Idea(symbol: "folder", text: "What’s left to do in my newest Timer chat in Codex?"), Idea(symbol: "repeat", text: "How much usage am I at?"),
        ]
      case "turns": turns = [open, day]
      case "failed": turns = [day, Turn(request: "Send the photo to Sam", status: "Messages isn’t signed in on your Mac.", hasFailed: true)]
      case "busy":
        turns = [day, Turn(request: "Find a table for two on Friday", status: "Opening Safari…", isBusy: true)]
        (isBusy, doing, line) = (true, .working, "Finding a table for two")
      case "talk": (turns, voice) = ([day], .listening)
      case "question":
        turns = [Turn(request: "Tell Sam I’m running late", status: "Waiting for you", isBusy: true)]
        question = Question(id: UUID(), title: "Send this message?", details: "Running ten minutes late, sorry!", place: "Messages, to Sam", yes: "Send")
        (isBusy, doing, line) = (true, .asking, "Waiting for your answer")
      case "screen": (turns, takesPasswords, takesKeys, takesFingers) = ([day], true, true, true); screen.pretend()
      case "screenask", "screenaskmac":
        (turns, takesPasswords, takesKeys, takesFingers) = ([day], true, true, true)
        screen.pretend(
          look == "screenaskmac"
            ? ScreenAsk(asker: "macOS", title: "“Meadow” would like to access the camera.", details: "To show you the garden while you are away.")
            : ScreenAsk(asker: "Claude", title: "Allow Claude to run this command?", details: "cd ~/Garden\nnpm run build -- --watch=false\nopen build/index.html", note: "Part of it is folded away on your Mac."))
      case "screentalk":
        (turns, voice, takesPasswords, takesKeys, takesFingers) = ([day], .listening, true, true, true)
        screen.pretend()
      case "asleep": phase = .asleep
      case "looking": phase = .looking
      case "watching": (turns, doing, line) = ([day], .watching, "Tells you when the download is done")
      default: break
      }
      isAwake = true
      switch look {
      // A Swoop on the Mac from before Noctal was in it.
      case "older":
        var old = Example.care
        old.noctal = nil
        (care, chats) = (old, ("", Array(Example.lines.prefix(3))))
      case "away":
        (care, usage) = (Example.care, Example.usage)
        remember()
        (phase, care, usage) = (.trouble("Your Mac can’t be reached."), nil, nil)
      default: showExample(true)
      }
      pretendOutside(look)
    }
    /// The same for what shows outside the app: `live` starts both Live Activities, `work` only the one for a request, and `news` sends one of each notification.
    private func pretendOutside(_ look: String) {
      var new = Glance()
      (new.mac, new.battery, new.rule) = (name, 82, AwakeRule(until: .now.addingTimeInterval(5400)))
      (new.windows, new.jobs) = (Example.usage.windows, Example.usage.jobs)
      (Shelf.glances, Shelf.device) = (false, Self.device)
      Shelf.save(new)
      if ["live", "work"].contains(look) {
        if look == "work" { new.rule = nil }
        (new.state.busy, new.state.line) = (true, "Finding a table for two")
        Task {
          // Coming on screen ends what they can see in the app.
          try? await Task.sleep(for: .seconds(1))
          Activities.shared.take(new, isLive: true)
          Activities.shared.leave(new, since: .now)
        }
      }
      Remote.refresh()
      guard look == "news" else { return }
      Task {
        await Herald.ask()
        Shelf.save(new, as: .told)
        (new.rule, new.battery) = (nil, 18)
        new.state.question = Question(id: UUID(), title: "Send this message?", details: "Running ten minutes late, sorry!", place: "Messages, to Sam", yes: "Send")
        for n in new.jobs.indices where new.jobs[n].state == .working { new.jobs[n].state = .waiting }
        await Herald.take(new)
      }
    }
  }
#endif
