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

/// The paired Mac: the connection, the call and what Swoop is doing there.
@MainActor
@Observable
final class Mac {
  static let shared = Mac()
  /// How the Mac knows this iPhone or iPad.
  private static let device = Device(id: UIDevice.current.identifierForVendor?.uuidString ?? "", name: UIDevice.current.name)
  enum Phase: Equatable { case unpaired, looking, connected, asleep, trouble(String) }
  enum Call: Equatable { case none, connecting, live(since: Date) }

  private(set) var phase = Phase.unpaired
  private(set) var name = ""
  // What Swoop is doing, piece by piece, so a view only follows what it shows.
  private(set) var heard = ""
  private(set) var question: Question?
  private(set) var isBusy = false
  private(set) var isListening = false
  private(set) var isLocked = false
  /// Next to what it was asked, such as keeping an eye on something.
  private(set) var doing = Doing.idle
  private(set) var line = ""
  /// What to suggest before anything was asked, from what they work on.
  private(set) var ideas = [Idea]()
  @ObservationIgnored private var state = MacState()
  @ObservationIgnored private var isFirst = true
  private(set) var turns = [Turn]()
  private(set) var call = Call.none
  private(set) var isMuted = false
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
  /// The Mac can tell when they are done talking.
  private(set) var canGuess = false
  private(set) var isAwake = false
  /// About the Mac itself, while that page is open.
  private(set) var care: MacCare?
  private(set) var chats: (search: String, lines: [ChatLine])?
  private(set) var chat: ChatPage?
  /// Swoop on the Mac has all of Noctal in it.
  private(set) var tellsUsage = false
  private(set) var usage: UsageReport?
  /// From the last time that page was open, for when the Mac can’t be reached.
  private(set) var last = LastSeen.load()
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
  var showsTitles = UserDefaults.standard.object(forKey: "showsTitles") as? Bool ?? true {
    didSet { UserDefaults.standard.set(showsTitles, forKey: "showsTitles") }
  }
  /// The bar on a call with what is being said.
  var showsWords = UserDefaults.standard.object(forKey: "showsWords") as? Bool ?? true {
    didSet { UserDefaults.standard.set(showsWords, forKey: "showsWords") }
  }
  /// The Mac sends when they are done talking. Otherwise they press to talk and to send.
  var sendsItself = UserDefaults.standard.object(forKey: "sendsItself") as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(sendsItself, forKey: "sendsItself")
      guard sendsItself != oldValue, isCalling, canGuess else { return }
      wire?.send(.guess(sendsItself))
      phone.mute(!sendsItself)
    }
  }
  /// This call works that way.
  var isHandsFree: Bool { sendsItself && canGuess }
  var display: UInt32? {
    didSet { if display != oldValue, screen.phase != .off { showScreen() } }
  }

  @ObservationIgnored private var pairing: Pairing?
  /// The pairing came from a code and isn’t kept yet.
  @ObservationIgnored private var isCode = false
  @ObservationIgnored private var wire: Wire?
  @ObservationIgnored private var link: Task<Void, Never>?
  @ObservationIgnored private let phone = Phone()
  @ObservationIgnored private var audio: CallAudio?
  @ObservationIgnored private var patience: Task<Void, Never>?
  @ObservationIgnored private var isActive = false
  @ObservationIgnored private var isCaring = false
  /// Keeps the app running for a moment after they left it.
  @ObservationIgnored private var lingering = UIBackgroundTaskIdentifier.invalid
  /// The Mac was just told to sleep.
  @ObservationIgnored private var sleeping: Task<Void, Never>?
  @ObservationIgnored private var skipsSaved = false

  private init() {
    pairing = Keychain.load()
    name = pairing?.mac ?? ""
    if pairing != nil { phase = .looking }
    screen.onNotice = { [weak self] in self?.notice = $0 }
    phone.onAudio = { [weak self] on in self?.sound(on) }
    phone.onMute = { [weak self] on in
      self?.turn(!on)
    }
    phone.onEnd = { [weak self] in self?.hungUp() }
  }

  var isConnected: Bool { phase == .connected }
  var isCalling: Bool { call != .none }
  /// They pressed to talk. iOS calls the rest of the call muted, so its own mute button and AirPods do the same.
  var isTalking: Bool { isCalling && !isMuted }
  var isLive: Bool { if case .live = call { true } else { false } }
  @ObservationIgnored private var finishing: Task<Void, Never>?
  var loudness: Double { isMuted ? 0 : audio?.loudness ?? 0 }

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
    hangUp()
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
    hangUp()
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
    LastSeen.forget()
    show(MacState())
  }

  // MARK: The connection

  /// The app came to the front, or went away.
  func isOnScreen(_ on: Bool) {
    guard on != isActive else { return }
    isActive = on
    if on {
      stopLingering()
      // A Mac that was put to sleep from here stays asleep until the person wants it back.
      if link == nil, phase != .asleep { connect() }
    } else {
      // Sharing ends here. Only the button starts it again.
      screen.stop()
      last?.save()
      // A password on its way still arrives. Otherwise its card closes, as it does with the connection.
      if password?.isSending != true { leavePassword() }
      if !isCalling { linger() }
    }
  }
  /// What was just asked still reaches the Mac and its news still comes in, for as long as iOS lets the app run,
  /// about half a minute. The Mac goes on with it either way.
  private func linger() {
    guard lingering == .invalid, link != nil else { return }
    lingering = UIApplication.shared.beginBackgroundTask(withName: "Mac") { [weak self] in
      MainActor.assumeIsolated {
        guard let self else { return }
        if !self.isActive, !self.isCalling { self.disconnect() }
        self.stopLingering()
      }
    }
    if lingering == .invalid { disconnect() }
  }
  private func stopLingering() {
    guard lingering != .invalid else { return }
    UIApplication.shared.endBackgroundTask(lingering)
    lingering = .invalid
  }
  private func disconnect() {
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
          self.isListening = false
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
          if self.isCalling, self.patience == nil { self.wait(30) }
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
    canGuess = welcome.guessesEnd == true
    phase = .connected
    if isCaring { follow(true) }
    if notice != Self.badCode { notice = nil }
    if case .live = call { stopWaiting() }
    wire.send(.aloud(speaksAnswers))
    if case .none = call {} else { sendCall() }
    try await withTaskCancellationHandler {
      for try await packet in wire.packets { receive(packet) }
    } onCancel: {
      wire.close()
    }
    throw Wire.Failure.closed
  }
  private func receive(_ packet: Packet) {
    if let sound = Sound.speech(packet) {
      if isCalling { audio?.play(sound.pcm, rate: sound.rate) }
      return
    }
    switch packet.fromMac {
    case .state(let new): show(new)
    case .hush: audio?.hush()
    case .ended(let why):
      if !why.isEmpty { notice = why }
      phone.dropped(.remoteEnded)
    // Presses go with the picture.
    case .unpressed, .holding: break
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
    case .usage(let new):
      usage = new
      remember()
    case .passwordBox(let box):
      notice = nil
      let entry = PasswordEntry(box)
      password = entry
      if box.unlocks == true { Task { await fillSaved(entry) } }
    case .passwordSaid(let id, let edits):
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
    (heard, question, isBusy, isListening, isLocked) = (new.heard, new.question, new.busy, new.listening && isCalling, new.locked)
    isAwake = new.awake == true
    if let found = new.ideas, found != ideas { ideas = found }
    // A Mac with an older Swoop only says whether it works.
    (doing, line) = (new.doing.flatMap(Doing.init) ?? (new.question != nil ? .asking : new.busy ? .working : .idle), new.line ?? "")
    if case .connecting = call, new.listening {
      stopWaiting()
      call = .live(since: .now)
      phone.connected()
      if isMuted { phone.mute(true) }
    }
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

  /// Shows what this can do before a Mac is paired.
  func showExample(_ on: Bool) {
    isExample = on
    tellsUsage = on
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
  func stop() { wire?.send(.stop) }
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
    case .open, .quit, .hotspot: break
    }
  }
  func lock() { wire?.send(.lock) }
  /// The Mac says so within a moment if it can't. Otherwise this stops looking for it, which would wake it up again.
  func sleep() {
    guard let wire else { return }
    notice = nil
    hangUp()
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

  /// The person pressed Show Mac Screen. Nothing else may start it: not a call, not opening the app,
  /// not turning the phone and not coming back to it.
  func showScreen() {
    guard let pairing, isConnected else { return }
    screen.start(pairing, as: Self.device, display: display)
  }
  func hideScreen() { screen.stop() }

  // MARK: The call

  func startCall() {
    guard !isCalling, pairing != nil else { return }
    Task {
      guard await AVAudioApplication.requestRecordPermission() else {
        notice = String(localized: "Turn on the microphone for Swoop in Settings to call your Mac.")
        return
      }
      guard !isCalling else { return }
      call = .connecting
      notice = nil
      isMuted = !sendsItself
      if link == nil { connect() }
      wait(15)
      do {
        try await phone.start(name)
        sendCall()
      } catch {
        notice = error.localizedDescription
        phone.dropped(.failed)
      }
    }
  }
  /// A call without the Mac ends by itself.
  private func wait(_ seconds: Double) {
    stopWaiting()
    patience = Task {
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled else { return }
      if notice == nil { notice = Wire.Failure.unreachable.localizedDescription }
      phone.dropped(call == .connecting ? .unanswered : .failed)
    }
  }
  private func stopWaiting() {
    patience?.cancel()
    patience = nil
  }
  func hangUp() { if isCalling { phone.end() } }
  /// Press to talk, press again to send it.
  func toggleTalk() { if isLive { phone.mute(!isMuted) } }
  /// They don't want to wait until the Mac is sure.
  func sendNow() { if isLive { wire?.send(.talk(false)) } }
  private func sendCall() {
    wire?.send(.call(true))
    if isHandsFree { return wire?.send(.guess(true)) ?? () }
    // An older Mac can't tell when they are done, so there they press to talk.
    if sendsItself, !isMuted { return phone.mute(true) }
    wire?.send(.talk(false))
    if isTalking { wire?.send(.talk(true)) }
  }
  private func turn(_ on: Bool) {
    guard isCalling, on == isMuted else { return }
    isMuted = !on
    if isHandsFree {
      // Only the microphone goes off. What was said until then is sent once the Mac hears that it is quiet.
      audio?.isMuted = !on
      return
    }
    if on {
      // Pressed again before the last turn was sent: it goes on.
      if let finishing {
        finishing.cancel()
        self.finishing = nil
        return
      }
      audio?.hush()
      wire?.send(.talk(true))
      audio?.isMuted = false
    } else {
      // The end of the last word is still in the microphone.
      finishing = Task {
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled else { return }
        finishing = nil
        audio?.isMuted = true
        wire?.send(.talk(false))
      }
    }
  }
  private func sound(_ on: Bool) {
    audio?.stop()
    audio = nil
    guard on, isCalling else { return }
    let audio = CallAudio { [weak self] data in
      Task { @MainActor in self?.wire?.send(Packet(.microphone, data)) }
    }
    audio.isMuted = isMuted
    do {
      try audio.start()
      self.audio = audio
    } catch {
      notice = error.localizedDescription
      phone.dropped(.failed)
    }
  }
  private func hungUp() {
    stopWaiting()
    audio?.stop()
    audio = nil
    finishing?.cancel()
    finishing = nil
    guard isCalling else { return }
    call = .none
    isMuted = false
    wire?.send(.call(false))
    if !isActive { disconnect() }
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
      (name, phase, takesCare, canGuess) = ("Studio Mac", .connected, true, true)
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
      case "call":
        turns = [day]
        (call, isListening) = (.live(since: .now), true)
      case "talk":
        turns = [day]
        (call, isListening, heard) = (.live(since: .now), true, "Move the physics review to five and tell Sam")
      case "question":
        turns = [Turn(request: "Tell Sam I’m running late", status: "Waiting for you", isBusy: true)]
        question = Question(id: UUID(), title: "Send this message?", details: "Running ten minutes late, sorry!", place: "Messages, to Sam", yes: "Send")
        (isBusy, doing, line) = (true, .asking, "Waiting for your answer")
      case "screen": (turns, takesPasswords, takesKeys, takesFingers) = ([day], true, true, true); screen.pretend()
      case "screencall":
        (turns, takesPasswords, takesKeys, takesFingers) = ([day], true, true, true)
        (call, isListening, heard) = (.live(since: .now), true, "Move the physics review to five and tell Sam")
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
    }
  }
#endif
