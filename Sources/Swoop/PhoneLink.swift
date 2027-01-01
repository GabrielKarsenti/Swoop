import AppKit
import Combine
import Network
import NoctalKit
import Policy

/// Lets the paired iPhone and iPad talk to Swoop and see this Mac's screen. Nothing listens on the
/// network until one is paired or a code is on screen. Each device has its own secret and its own
/// port, and a connection has to prove it knows the secret before a single message is read.
@MainActor
final class PhoneLink {
  private(set) weak var app: AppDelegate?
  let session: Session
  private let store: PhoneStore
  private let port: UInt16
  /// One for each secret, by the name it is announced with.
  private var doors = [String: NWListener]()
  private(set) var guests = [UUID: Guest]()
  /// How much was used when it was read last, and the one who reads it now.
  var lastUsed: UsageReport?
  var reading: Task<Void, Never>?
  private(set) var devices = [PairedDevice]()
  /// A code on screen that no device has used yet.
  private(set) var offer: (pairing: Pairing, until: Date)?
  private var lapse: Task<Void, Never>?
  private(set) var problem = ""
  /// Something the window or the menu shows has changed.
  var onChange: () -> Void = {}

  // The call. There is one at a time.
  private var callerID: UUID?
  var caller: Guest? { callerID.flatMap { guests[$0] } }
  var calling: Bool { callerID != nil || sound != nil }
  /// The microphone and the speaker of a call on this Mac itself, where the person talks hands-free.
  private var sound: CallSound?
  var callsHere: Bool { sound != nil }
  private var speaksAloud: Bool { callsHere || caller?.aloud == true }
  /// When somebody last said something on a call on this Mac.
  private var spoke = 0.0
  private var idle: Task<Void, Never>?
  /// The password card on a phone. There is one at a time.
  var card: PasswordCard?
  private let talker = Worker(.speech)
  private var saying: Task<Void, Never>?
  private var said = ""
  /// When the phone will have played everything that was sent.
  private var playing = 0.0
  private var opened = -10.0
  /// They pressed to talk and haven't pressed again.
  private var talking = false
  /// Came up while they were talking.
  private var unsaid = ""
  private var awake: NSObjectProtocol?
  private var leaving: Task<Void, Never>?
  /// What was read out last of the things that came up next to a request.
  private var toldAside = ""
  /// The last phone just left a Mac that is only awake for it.
  var resting: Task<Void, Never>?
  /// Wrong passwords for the lock screen.
  var tries = UnlockTries()

  private var following: AnyCancellable?
  private var state = MacState()
  private var request = ""
  private var lastQuestion = ""
  /// What they typed on the phone. That stays the way they wrote it.
  private var typed = ""
  /// The spoken request the way it was meant, for the phone to show.
  private var clean = (of: "", text: "")
  private let polisher = Polisher()
  private var cleaning: Task<Void, Never>?
  private var asked: (text: String, id: UUID)?
  /// What to suggest on the phone's first screen.
  private var ideas: (at: Date, all: [Idea])?
  private var thinking: Task<Void, Never>?

  init(_ app: AppDelegate, store: PhoneStore, port: UInt16 = Pairing.port) {
    (self.app, session, self.store, self.port) = (app, app.session, store, port)
    session.onFar = { [weak self] text, ended in self?.hears(text, ended) == true }
    session.isEcho = { [weak self] text in
      guard let self else { return false }
      return ProcessInfo.processInfo.systemUptime < self.playing && CallVoice.isEcho(text, of: self.said)
    }
    session.onSleep = { [weak self] in
      if self?.callsHere == true { self?.hangUp() } else if self?.calling == true { self?.endCall("You told Swoop to stop listening.") }
    }
    for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
      DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated {
          if !AppDelegate.locked { self?.tries.opened() }
          self?.update()
        }
      }
    }
  }

  // MARK: Pairing

  var allowed: Bool {
    get { !session.preferences.bool(forKey: "phoneOff") }
    set {
      session.preferences.set(!newValue, forKey: "phoneOff")
      if newValue { start() } else { shut() }
      onChange()
    }
  }
  /// The paired devices may press what they see on the screen.
  var presses: Bool {
    get { !session.preferences.bool(forKey: "touchOff") }
    set {
      session.preferences.set(!newValue, forKey: "touchOff")
      onChange()
    }
  }
  private var talks: [Guest] { guests.values.filter { $0.channel == .talk && $0.renewed == nil } }
  var watching: Bool { guests.values.contains { $0.cast != nil } }
  func isConnected(_ id: PairedDevice.ID) -> Bool { talks.contains { $0.pairing.name == id } }

  func start() {
    if devices.isEmpty { devices = store.load() }
    if allowed { devices.forEach { open($0.pairing) } }
    if let offer { open(offer.pairing) }
  }
  /// A new code. Devices that are paired already keep working meanwhile.
  func makeCode() -> Pairing {
    cancelCode()
    let taken = Set(devices.map(\.pairing.port))
    let next = Pairing.fresh(
      mac: Self.name, hosts: Addresses.current(), port: (port..<port + 32).first { !taken.contains($0) } ?? port)
    offer = (next, Date().addingTimeInterval(Pairing.patience))
    lapse = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Pairing.patience))
      if !Task.isCancelled { self?.cancelCode() }
    }
    open(next)
    onChange()
    return next
  }
  func cancelCode() {
    lapse?.cancel()
    guard let old = offer?.pairing else { return }
    offer = nil
    doors.removeValue(forKey: old.name)?.cancel()
    onChange()
  }
  func forget(_ id: PairedDevice.ID) {
    devices.removeAll { $0.id == id }
    store.save(devices)
    doors.removeValue(forKey: id)?.cancel()
    guests.values.filter { $0.pairing.name == id }.forEach(gone)
    refresh()
  }
  static let name: String = {
    let name = Host.current().localizedName ?? "Mac"
    return String(name.prefix(60))
  }()

  // MARK: The door

  /// Listen for the one device that knows this secret.
  private func open(_ expected: Pairing, tries: Int = 0) {
    doors.removeValue(forKey: expected.name)?.cancel()
    problem = ""
    let parameters = expected.parameters()
    parameters.allowLocalEndpointReuse = true
    // Always the same port, so the device also finds it where Bonjour doesn't reach.
    guard let door = try? NWListener(using: parameters, on: tries < 3 ? NWEndpoint.Port(rawValue: expected.port) ?? .any : .any) else {
      problem = "Your iPhone or iPad can’t connect, because this Mac didn’t open a port."
      return
    }
    door.service = NWListener.Service(name: expected.name, type: Pairing.service)
    door.newConnectionHandler = { [weak self] connection in
      MainActor.assumeIsolated { self?.welcome(connection, expected) }
    }
    door.stateUpdateHandler = { [weak self, weak door] state in
      MainActor.assumeIsolated {
        guard let self, let door, self.doors[expected.name] === door else { return }
        switch state {
        case .waiting(.posix(.EADDRINUSE)), .failed:
          // The last listener may still be closing, or the network is changing.
          door.cancel()
          if tries > 2 {
            self.problem = "Your iPhone or iPad can’t connect right now. Swoop keeps trying."
            self.onChange()
          }
          Task { [weak self] in
            try? await Task.sleep(for: .seconds(tries < 3 ? 1 : 10))
            if let self, self.doors[expected.name] === door { self.open(expected, tries: tries + 1) }
          }
        default: break
        }
      }
    }
    doors[expected.name] = door
    door.start(queue: .main)
  }
  /// Off for everyone.
  func shut() {
    doors.values.forEach { $0.cancel() }
    doors = [:]
    offer = nil
    lapse?.cancel()
    if callerID != nil { endCall(nil) }
    if let card { close(card, "") }
    guests.values.forEach { $0.close() }
    guests = [:]
    refresh()
  }
  private func welcome(_ connection: NWConnection, _ expected: Pairing) {
    // A few at most, and none that only sits there.
    guard guests.count < 16 else { return connection.cancel() }
    let guest = Guest(connection, expected)
    guests[guest.id] = guest
    guest.onPacket = { [weak self, weak guest] packet in
      guard let self, let guest else { return }
      self.receive(packet, from: guest)
    }
    guest.onEnd = { [weak self, weak guest] in
      guard let self, let guest else { return }
      self.gone(guest)
    }
    guest.start()
  }
  /// It said what it had to say.
  func leave(_ guest: Guest) { gone(guest) }
  private func gone(_ guest: Guest) {
    guard guests.removeValue(forKey: guest.id) != nil else { return }
    guest.close()
    guest.exports?.drop()
    if let card, card.guest == guest.id { close(card, "") }
    if guest.id == callerID { endCall(nil) }
    if talks.isEmpty, !callsHere { following = nil }
    refresh()
  }
  private func refresh() {
    let active = calling || watching
    if active, awake == nil {
      // A phone can't wake a display, so it stays on while one is looking.
      awake = ProcessInfo.processInfo.beginActivity(
        options: [.userInitiated, .idleDisplaySleepDisabled, .idleSystemSleepDisabled], reason: callsHere ? "On a call with Swoop" : "An iPhone or iPad is using Swoop")
    } else if !active, let awake {
      ProcessInfo.processInfo.endActivity(awake)
      self.awake = nil
    }
    app?.showState()
    holdAwake()
    onChange()
  }

  // MARK: What the phone says

  private func receive(_ packet: Packet, from guest: Guest) {
    if packet.kind == .microphone {
      if guest.id == callerID { hear(packet.body) }
      return
    }
    guard let message = packet.fromPhone else { return }
    guard guest.channel != nil else {
      if case .hello(let version, let device, let channel) = message { greet(guest, version, device, channel) }
      return
    }
    if guest.channel == .screen {
      switch message {
      case .watch(let pixels, let display): show(guest, pixels, display)
      case .redraw: guest.cast?.redraw()
      case .press(let press): self.press(press, guest)
      case .swipe(let swipe): self.swipe(swipe, guest)
      case .finger(let finger): self.finger(finger, guest)
      case .type(let typed): type(typed, guest)
      case .key(let name): key(name, guest)
      case .decide(let id, let yes): decide(id, yes, guest)
      default: break
      }
      return
    }
    if guest.channel == .glance { return glanced(message, guest) }
    switch message {
    case .kept: keep(guest)
    // Nothing else until the secret from the code is replaced.
    case _ where guest.renewed != nil: break
    case .say(let text): say(text, guest)
    case .call(true): startCall(guest)
    case .call(false): if guest.id == callerID { endCall(nil) }
    case .talk(let on): if guest.id == callerID { talk(on) }
    case .guess(let on): if guest.id == callerID { guess(on) }
    case .aloud(let on):
      guest.aloud = on
      if !on, guest.id == callerID { hush() }
    case .stop: stop()
    case .answer(let id, let yes): answer(id, yes, guest)
    case .askPassword: askPassword(guest)
    case .password(let id, let text): fill(id, text, guest)
    case .leavePassword(let id): if let card, card.id == id, card.guest == guest.id { close(card, "") }
    case .unpair: forget(guest.pairing.name)
    default: _ = tend(message, guest)
    }
  }
  private func greet(_ guest: Guest, _ version: Int, _ device: Device, _ channel: PhoneMessage.Channel) {
    guard version == Link.version else {
      guest.send(.trouble(version > Link.version ? "Update Swoop on your Mac." : "Update Swoop on this device."))
      return guest.close(after: true)
    }
    let known = devices.firstIndex { $0.pairing.secret == guest.pairing.secret }
    guard known != nil || channel == .talk && offer?.pairing.secret == guest.pairing.secret else { return gone(guest) }
    // The device tries every way here at once and keeps the first that answers. At home several arrive together,
    // so only the first gets an answer. Otherwise each would close the one before, and the device is left with none.
    let clock = ProcessInfo.processInfo.systemUptime
    if channel == .glance {
      guard takesGlance(guest) else { return gone(guest) }
      (guest.greeted, guest.device, guest.channel) = (clock, device, channel)
      return guest.send(.welcome(welcome(to: guest)))
    }
    guard !guests.values.contains(where: {
      $0.id != guest.id && $0.pairing.name == guest.pairing.name && $0.channel == channel && clock - $0.greeted < 1
    }) else { return gone(guest) }
    guest.greeted = clock
    guest.device = Device(id: String(device.id.prefix(60)), name: String(device.name.filter { !$0.isNewline }.prefix(40)))
    guest.channel = channel
    guest.renewed = known == nil ? guest.pairing.renewed() : nil
    if channel == .talk, known != nil, Machine.root.isHalfAwake {
      // It came through while the Mac was only up for a moment, so the Mac wakes up and stays that way.
      app?.noctal.hold(true)
      wake()
    }
    // A device that comes back on another network leaves its old connection behind.
    guests.values.filter { $0.id != guest.id && $0.pairing.name == guest.pairing.name && $0.channel == channel }.forEach(gone)
    if let known, devices[known].device != guest.device {
      devices[known].device = guest.device
      store.save(devices)
    }
    guest.send(.welcome(welcome(to: guest)))
    guard channel == .talk, known != nil else { return }
    follow(guest)
    refresh()
  }
  private func welcome(to guest: Guest) -> Welcome {
    Welcome(
      mac: Self.name, hosts: Addresses.current(), port: doors[guest.pairing.name]?.port?.rawValue ?? guest.pairing.port,
      displays: Self.displays, renewed: guest.renewed, wakes: Addresses.hardware())
  }
  /// The device has the new secret, so the one in the code is worth nothing from here on.
  private func keep(_ guest: Guest) {
    guard let renewed = guest.renewed, offer?.pairing.secret == guest.pairing.secret else { return }
    // Paired again, it takes its own place.
    let before = devices.filter { $0.device.id == guest.device.id }
    let after = devices.filter { $0.device.id != guest.device.id } + [PairedDevice(device: guest.device, pairing: renewed)]
    guard store.save(after) else {
      guest.send(.trouble("This Mac couldn’t save the pairing in its keychain."))
      return guest.close(after: true)
    }
    (devices, guest.pairing, guest.renewed, offer) = (after, renewed, nil, nil)
    lapse?.cancel()
    for old in before {
      doors.removeValue(forKey: old.id)?.cancel()
      guests.values.filter { $0.pairing.name == old.id }.forEach(gone)
    }
    // Anyone else who came in with the code leaves.
    guests.values.filter { $0.id != guest.id && $0.pairing.name == renewed.name }.forEach(gone)
    if allowed { open(renewed) } else { allowed = true }
    follow(guest)
    refresh()
  }
  private static var displays: [Welcome.Display] {
    NSScreen.screens.compactMap { screen in
      (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map {
        Welcome.Display(id: $0.uint32Value, name: screen.localizedName)
      }
    }
  }

  // MARK: Requests

  func say(_ text: String, _ guest: Guest) {
    let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
    guard !text.isEmpty, let app else { return }
    if Rules.isStop(text), !session.stopIsNo(text) {
      stop()
      if Rules.stopsAll(text) { session.halt() }
      return
    }
    if calling, guest.id == callerID, Goodbye.rest(of: text, moment) == "" { return endCall("") }
    // Typed out, it is exactly the password, so nothing is read into it.
    if let rest = SpokenPassword.opens(text) { return askPassword(guest, rest.isEmpty ? [] : [.add(rest)]) }
    if AwakeWish.unlocks(text) {
      return AppDelegate.locked ? askPassword(guest) : guest.send(.trouble("Your Mac isn’t locked."))
    }
    wake()
    hush()
    (request, typed) = (text, text)
    app.host()
    session.enter(text)
  }
  func stop() {
    hush()
    if session.recording { session.cancelAction("Stopped. Still listening.") } else { session.stop() }
  }
  func answer(_ id: UUID, _ yes: Bool, _ guest: Guest?) {
    guard let waiting = session.proposal, waiting.id == id else { return guest?.send(.trouble("That question isn’t open any more.")) ?? () }
    hush()
    if yes {
      session.approve()
    } else if session.recording {
      session.cancelAction("Cancelled. Still listening.")
    } else {
      session.stop("Cancelled")
    }
  }
  /// The display may be asleep, and macOS only wakes it for a person.
  func wake() { Machine.wake() }

  // MARK: What the phone shows

  private func watch() {
    guard following == nil else { return }
    // Whatever was going on before anyone connected isn't news to read out.
    state = now
    following = session.objectWillChange.receive(on: RunLoop.main)
      .throttle(for: .milliseconds(90), scheduler: RunLoop.main, latest: true)
      .sink { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
  }
  private func follow(_ guest: Guest) {
    watch()
    guest.send(.state(now))
    suggest()
  }
  /// Looks at what they worked on, when a phone connects and the last look is a while ago.
  private func suggest() {
    guard let app, thinking == nil, ideas.map({ Date().timeIntervalSince($0.at) > 300 }) ?? true else { return }
    let book = app.chats
    thinking = Task { [weak self] in
      let chats = await book.named()
      guard let self else { return }
      let mind = self.session.mind
      let all = Ideas.make(chats: chats, entries: self.session.records.journal.entries, at: Date())
      self.ideas = (Date(), all.map { Idea(symbol: $0.symbol, text: mind.shown($0.text)) })
      self.thinking = nil
      self.update()
    }
  }
  func update() {
    // The microphone never stays on by itself. Whatever stopped the listening ends the call, and so does the lock.
    if callsHere, !session.recording || AppDelegate.locked { hangUp() }
    if session.guessesEnd, !unsaid.isEmpty, !hasTheFloor {
      // What sounded like them was nothing.
      let line = unsaid
      unsaid = ""
      speak(line)
    }
    if session.aside.isEmpty { toldAside = "" }
    let next = now
    tidy()
    guard next != state else { return }
    let old = state
    state = next
    talks.forEach { $0.send(.state(next)) }
    if let question = next.question, question.yes.isEmpty, question.id != old.question?.id, ActionPolicy.secret(question.title), card == nil, let caller {
      // The answer is a password, so it goes on the card and not to Claude.
      askPassword(caller, quietly: true)
    }
    if speaksAloud {
      if let line = CallVoice.line(old, next) {
        speak(line)
      } else if next.status != old.status, next.status == session.aside, !next.status.isEmpty, toldAside != next.status {
        // Something that came up next to the running request, such as a reminder. Once is enough.
        toldAside = next.status
        speak(CallVoice.readable(session.newestAside))
        session.sawNews()
      }
    }
    let works = next.busy || next.question != nil
    guard works != (old.busy || old.question != nil) else { return }
    leaving?.cancel()
    if works {
      app?.showHosted()
    } else {
      leaving = Task { [weak self] in
        try? await Task.sleep(for: .seconds(6))
        if !Task.isCancelled { self?.app?.hideHosted() }
      }
    }
  }
  /// Takes “um” and false starts out of a spoken request and fixes misheard names. Swoop acts on what was said
  /// and doesn't wait for this. The phone shows the words as heard until it is ready.
  private func tidy() {
    guard !talks.isEmpty, clean.of != request else { return }
    cleaning?.cancel()
    clean = (request, "")
    let raw = request
    guard !raw.isEmpty, raw == session.goal || raw == session.question, raw != typed, session.asker.isEmpty, !session.sealed, raw.count <= 4000 else { return }
    let said = Spoken.names(session.mind.spelled(raw))
    polisher.enabled = session.polishes
    polisher.begin(session.mind.vault)
    cleaning = Task { [weak self] in
      guard let text = await self?.polisher.finish([said]), !Task.isCancelled, let self, self.clean.of == raw, !text.isEmpty else { return }
      self.clean.text = text
      self.update()
    }
  }
  var shownState: MacState { now }
  private var now: MacState {
    var now = MacState()
    if session.lasting, !session.unread.isEmpty {
      // It isn't the answer to what they asked last, which may still be there when that one failed.
      request = "From your Mac, " + session.announced.formatted(date: .omitted, time: .shortened)
    } else if !session.goal.isEmpty {
      request = (session.asker.isEmpty ? "" : session.asker + " asked: ") + session.goal
    } else if session.question != lastQuestion, !session.question.isEmpty, !session.sealed {
      // It was answered so fast that nobody saw it as the goal.
      request = (session.asker.isEmpty ? "" : session.asker + " asked: ") + session.question
    }
    lastQuestion = session.question
    now.request = session.mind.shown(request)
    if clean.of == request, !clean.text.isEmpty, !session.sealed { now.clean = clean.text }
    now.status = session.works && !session.counting && !session.aside.isEmpty ? session.aside : session.visible(session.status)
    now.heard = callerID != nil && session.microphone.isFar ? session.mind.shown(session.heard) : ""
    let answer = session.visible(session.result)
    now.answer = String((answer.isEmpty || session.failed ? answer : session.shows(answer)).prefix(6000))
    now.busy = session.busy
    now.listening = callerID != nil && session.recording && session.microphone.isFar
    now.failed = session.failed
    now.front = session.target?.name ?? ""
    now.locked = AppDelegate.locked
    now.awake = app?.noctal.rule != nil
    now.sees = session.screen
    now.ideas = ideas?.all
    if let state = app?.now {
      now.doing = state.doing.rawValue
      now.line = session.mind.shown(String(state.line.prefix(300)))
    }
    if let waiting = session.proposal {
      now.question = Question(
        id: waiting.id, title: waiting.title, details: session.sealed ? "" : String(waiting.details.prefix(3000)),
        place: [waiting.targetName, waiting.place].filter { !$0.isEmpty }.joined(separator: " · "), yes: waiting.yes?.button ?? "Do It")
    } else if let text = session.pursuit?.question {
      if asked?.text != text { asked = (text, UUID()) }
      now.question = asked.map { Question(id: $0.id, title: $0.text) }
    } else {
      asked = nil
    }
    return now
  }

  // MARK: The call

  private func startCall(_ guest: Guest) {
    guard guest.id != callerID else { return }
    if let caller {
      // Picked up on the other device.
      hush()
      caller.send(.ended("Your \(guest.device.name) is talking to the Mac now."))
    }
    if callsHere { hangUp() }
    callerID = guest.id
    (said, playing, opened) = ("", 0, -10)
    (talking, unsaid, session.takesTurns, session.guessesEnd) = (false, "", false, false)
    wake()
    // One listener at a time. Whatever the Mac was hearing stops here.
    if session.recording, !session.microphone.isFar { _ = session.quiet() }
    if !session.recording { listen() }
    Task { _ = try? await talker.call(Request(op: "warmOutput")) }
    guest.send(.state(now))
    refresh()
  }
  /// The person at this Mac talks hands-free. Swoop tells when they are done and answers out loud.
  func callHere() {
    guard !callsHere, !AppDelegate.locked else { return }
    if callerID != nil { endCall("Your Mac is listening to you itself now.") }
    if session.recording { _ = session.quiet() }
    (said, playing, opened) = ("", 0, -10)
    (talking, unsaid, session.takesTurns, session.guessesEnd) = (false, "", true, true)
    // The words of an old answer aren't news.
    state = now
    watch()
    let sound = CallSound(prefersMac: session.macMic, loudness: session.loudness) { [weak self] samples in
      DispatchQueue.main.async {
        MainActor.assumeIsolated {
          guard let self, self.callsHere else { return }
          self.session.microphone.add(.init(samples, rate: Sound.microphoneRate))
        }
      }
    } onTrouble: { [weak self] text in
      DispatchQueue.main.async { MainActor.assumeIsolated { self?.hangUp(text) } }
    }
    self.sound = sound
    session.onLoudness = { [weak sound] in sound?.setLoudness($0) }
    session.listen(keeping: true, far: true, here: true)
    guard session.recording else { return endCall(nil) }
    session.microphone.add(.begins)
    sound.start()
    Task { _ = try? await talker.call(Request(op: "warmOutput")) }
    spoke = ProcessInfo.processInfo.systemUptime
    idle = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(20))
        guard !Task.isCancelled, let self else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if self.session.works || self.session.proposal != nil || now < self.playing { self.spoke = now }
        // Nobody forgets an open microphone for long.
        if now - self.spoke > Self.patience { self.hangUp() }
      }
    }
    refresh()
  }
  /// Seconds without a word from anybody after which a call on this Mac ends.
  private static let patience = 600.0
  /// Ends a call on this Mac and puts the box back the way it was. With `trouble`, it says why.
  func hangUp(_ trouble: String? = nil) {
    guard callsHere else { return }
    endCall(nil)
    app?.callEnded(trouble)
  }
  private func listen() {
    let now = ProcessInfo.processInfo.systemUptime
    // Something keeps going wrong, so don't try again with each sound.
    guard now - opened > 2 else { return }
    opened = now
    app?.host()
    session.listen(keeping: true, far: true)
    if talking { session.microphone.add(.begins) }
  }
  /// They pressed to talk, or are done.
  private func talk(_ on: Bool) {
    session.takesTurns = true
    if session.guessesEnd {
      // Nothing to begin here. The microphone is open, and this only says that they don't want to wait.
      if !on, session.recording { session.microphone.add(.ends) }
      return
    }
    let was = talking
    talking = on
    if on {
      unsaid = ""
      hush()
      if session.recording { session.microphone.add(.begins) } else { listen() }
    } else if was {
      session.microphone.add(.ends)
      if session.heard.isEmpty, !unsaid.isEmpty { speak(unsaid) }
      unsaid = ""
    }
  }
  /// Swoop tells when they are done, or they press.
  private func guess(_ on: Bool) {
    guard on != session.guessesEnd || !session.takesTurns else { return }
    (talking, unsaid, session.takesTurns, session.guessesEnd) = (false, "", true, on)
    if session.recording { session.microphone.add(.begins) }
  }
  /// Nobody talks over the person.
  private var hasTheFloor: Bool { talking || session.guessesEnd && !session.heard.isEmpty }
  func endCall(_ why: String?) {
    guard calling else { return }
    hush()
    talker.cancel()
    // Hanging up in the middle of a turn sends nothing.
    if session.microphone.isFar { if session.takesTurns { _ = session.quiet() } else { session.release() } }
    (talking, unsaid, session.takesTurns, session.guessesEnd) = (false, "", false, false)
    if let why { caller?.send(.ended(why)) }
    callerID = nil
    idle?.cancel()
    sound?.stop()
    sound = nil
    if talks.isEmpty { following = nil }
    refresh()
  }
  private func hear(_ data: Data) {
    guard calling, data.count <= 64_000 else { return }
    if !session.recording { listen() }
    let samples = Sound.floats(data)
    guard !samples.isEmpty else { return }
    session.microphone.add(.init(data: samples.withUnsafeBytes { Data($0) }, rate: Sound.microphoneRate))
  }
  /// Words from the phone, before Swoop acts on them.
  private func hears(_ text: String, _ ended: Bool) -> Bool {
    spoke = ProcessInfo.processInfo.systemUptime
    if let taken = keepsPrivate(text, ended) { return taken }
    #if LAB
      Lab.note("hears \(ended ? "whole" : "part") “\(text)”, talking \(ProcessInfo.processInfo.systemUptime < playing), said “\(said)”")
    #endif
    if ProcessInfo.processInfo.systemUptime < playing {
      if CallVoice.isEcho(text, of: said) { return true }
      // They are talking over it, so it stops talking.
      if text.split(separator: " ").count > 1 || Rules.isStop(text) { hush() }
    }
    guard ended else { return false }
    // Whatever that was about, there is something newer now.
    if session.guessesEnd { unsaid = "" }
    if AwakeWish.unlocks(text), AppDelegate.locked, let caller {
      askPassword(caller)
      return true
    }
    if callsHere, let rest = Goodbye.rest(of: text, moment) {
      Task {
        guard self.callsHere else { return }
        if rest.isEmpty { return self.hangUp() }
        self.endCall(nil)
        self.app?.callEnded(then: Spoken.fix(self.session.mind.spelled(rest)))
      }
      return true
    }
    if let rest = Goodbye.rest(of: text, moment), let caller {
      Task {
        self.endCall("")
        // “Open Safari and then hang up.”
        if !rest.isEmpty { self.say(Spoken.fix(self.session.mind.spelled(rest)), caller) }
      }
      return true
    }
    if let waiting = session.proposal, let yes = CallVoice.reply(text) {
      answer(waiting.id, yes, caller)
      return true
    }
    return false
  }
  /// What a goodbye could be besides the end of the call.
  private var moment: Goodbye.Moment {
    session.typist != nil ? .typing : session.pursuit?.question != nil ? .answering : .open
  }
  /// True for words that may be a password. They are handled here and go no further.
  private func keepsPrivate(_ text: String, _ ended: Bool) -> Bool? {
    guard let caller else { return nil }
    if let card, card.guest == caller.id {
      if ProcessInfo.processInfo.systemUptime < playing {
        if CallVoice.isEcho(text, of: said) { return true }
        hush()
      }
      guard ended else { return true }
      if Goodbye.rest(of: text, .answering) == "" { Task { self.endCall("") } } else { spell(text, card) }
      return true
    }
    if SpokenPassword.mayOpen(text) {
      guard ended else { return true }
      guard let rest = SpokenPassword.opens(text) else { return nil }
      hush()
      askPassword(caller, SpokenPassword.read(rest))
      return true
    }
    if ended, let words = SpokenPassword.fills(text) {
      hush()
      askPassword(caller, SpokenPassword.read(words))
      return true
    }
    return nil
  }
  func speak(_ line: String) {
    // Never over them.
    guard !hasTheFloor else { return unsaid = line }
    saying?.cancel()
    said = line
    #if LAB
      Lab.note("speaks “\(line)”")
    #endif
    saying = Task { [weak self] in
      for piece in CallVoice.pieces(line) {
        guard let self, !Task.isCancelled, let reply = try? await self.talker.call(Request(op: "speak", text: piece)),
          !Task.isCancelled, self.calling, let wave = reply.audio.flatMap(Sound.wave)
        else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // What was heard arrives a moment after it was said.
        self.playing = max(now, self.playing - 1.5) + Double(wave.pcm.count / 2) / Double(wave.rate) + 1.5
        if let sound = self.sound { sound.play(wave.pcm, rate: Double(wave.rate)) } else { self.caller?.send(Sound.speech(wave.pcm, rate: wave.rate)) }
      }
    }
  }
  private func hush() {
    saying?.cancel()
    saying = nil
    guard ProcessInfo.processInfo.systemUptime < playing else { return }
    playing = 0
    #if LAB
      Lab.note("hush")
    #endif
    sound?.hush()
    caller?.send(.hush)
  }

  /// The person at the Mac ends whatever the phone is doing.
  func dismiss() {
    hangUp()
    endCall("It was stopped on your Mac.")
    for guest in guests.values where guest.cast != nil {
      guest.send(.trouble("Your Mac stopped sharing its screen."))
      guest.close(after: true)
      guests[guest.id] = nil
    }
    refresh()
  }

  // MARK: The screen

  private func show(_ guest: Guest, _ pixels: Int, _ display: UInt32?) {
    session.refreshPermissions()
    guard session.screen else {
      guest.send(.trouble("Turn on Screen Recording for Swoop on your Mac, in its Settings."))
      return
    }
    wake()
    let cast = guest.cast ?? ScreenCast(guest.connection)
    guest.cast = cast
    cast.onEnd = { [weak self, weak guest] text in
      guard let guest else { return }
      guest.cast = nil
      guest.finger.drop()
      guest.asks.stop()
      guest.send(.trouble(text))
      self?.refresh()
    }
    Task {
      do {
        try await cast.start(display: display, pixels: min(max(pixels, 640), 3840))
        if guest.cast === cast { ask(guest) }
      } catch {
        cast.stop()
        guest.cast = nil
        guest.send(.trouble("The screen can’t be shown. " + error.localizedDescription))
        refresh()
      }
    }
    refresh()
  }
}

extension Assent {
  var button: String {
    switch self {
    case .send: return "Send"
    case .delete: return "Delete"
    case .pay: return "Pay"
    case .act: return "Do It"
    }
  }
}

/// One connection from an iPhone or iPad.
@MainActor
final class Guest {
  let id = UUID()
  let connection: NWConnection
  var pairing: Pairing
  var renewed: Pairing?
  var device = Device(id: "", name: "")
  var aloud = true
  var channel: PhoneMessage.Channel?
  /// When it said hello.
  var greeted = -10.0
  var cast: ScreenCast?
  var presses = PressCount()
  let finger = MovingFinger()
  /// What waits for a yes on the screen it shows.
  let asks = ScreenAsks()
  /// Hears about the Mac itself while its page is open.
  var caring: AnyCancellable?
  /// The same for how much was used. `check` asks for new numbers, unless there are some from the last so many seconds.
  var using: (check: (TimeInterval) -> Void, end: AnyCancellable)?
  /// Hears how things are, for its widgets and notifications.
  var glancing: AnyCancellable?
  /// Takes an export that it sends.
  var exports: ExportBox?
  /// Three fingers went down, and the Mac shows the windows of one app.
  var showsWindows = false
  /// Presses go one after the other.
  var pressing: Task<Void, Never>?
  var onPacket: (Packet) -> Void = { _ in }
  var onEnd: () -> Void = {}
  private var reader = PacketReader()
  private var closed = false

  init(_ connection: NWConnection, _ pairing: Pairing) {
    (self.connection, self.pairing) = (connection, pairing)
  }
  func start() {
    connection.stateUpdateHandler = { [weak self] state in
      MainActor.assumeIsolated {
        guard let self else { return }
        switch state {
        case .ready: self.read()
        case .failed, .cancelled, .waiting: self.onEnd()
        default: break
        }
      }
    }
    connection.start(queue: .main)
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(10))
      if let self, self.channel == nil { self.onEnd() }
    }
  }
  private func read() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, done, error in
      MainActor.assumeIsolated {
        guard let self, !self.closed else { return }
        if let data {
          guard let packets = try? self.reader.add(data) else { return self.onEnd() }
          packets.forEach(self.onPacket)
        }
        if done || error != nil { self.onEnd() } else { self.read() }
      }
    }
  }
  func send(_ message: MacMessage) {
    if let packet = try? Packet(message) { send(packet) }
  }
  func send(_ packet: Packet) {
    guard !closed else { return }
    connection.send(content: packet.data, completion: .idempotent)
  }
  func close(after: Bool = false) {
    guard !closed else { return }
    closed = true
    (caring, using, glancing) = (nil, nil, nil)
    finger.drop()
    finger.still()
    asks.stop()
    cast?.stop()
    cast = nil
    if after {
      connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [connection] _ in connection.cancel() })
    } else {
      connection.cancel()
    }
  }
}
